import copy
import json
from pathlib import Path
from backend.check_audit import audit
from backend.creator_checks import PACK,RULES,freeze,load
from backend.regression_memory import save,list_cases,retire
from backend.builds import BuildStore
from backend.build_api import RememberCorrection
from test_builds import BuildFixture,fixture

BODY='Marigold Media offers USD 1650 for 2 Instagram reels, due 2027-01-07.'
EXPECTED={'budget':1650.0,'currency':'USD','deadline':'2027-01-07','deliverables':['2 Instagram reels'],'needs_review':False}

class CheckLearningTests(BuildFixture):
    def remember(self,job,**updates):
        return save(self.store,job['id'],**{'body':BODY,'expected':copy.deepcopy(EXPECTED),'reason':'Explicit price and date should be preserved.','synthetic':True,'approved':True,**updates})

    def test_audit_catches_wrong_outputs_and_exposes_weak_or_overstrict_validator(self):
        pack=json.loads(PACK.read_text());report=audit(pack,RULES)
        self.assertEqual(report['status'],'passed');self.assertGreaterEqual(report['faults_caught'],9)
        self.assertEqual(report['controls_accepted'],1)
        permissive=lambda pack,output,rule:[{'passed':True}]
        weak=audit(pack,RULES,permissive)
        self.assertEqual(weak['faults_caught'],0);self.assertEqual(weak['status'],'needs_attention')
        rejecting=lambda pack,output,rule:[{'passed':False}]
        strict=audit(pack,RULES,rejecting)
        self.assertEqual(strict['controls_accepted'],0);self.assertEqual(strict['status'],'needs_attention')
        self.assertEqual(audit(pack,[])['status'],'unsupported')

    def test_memory_approval_grounding_and_conflicting_labels(self):
        job=self.store.create(self.spec())
        with self.assertRaises(ValueError):self.remember(job,approved=False)
        invented={**EXPECTED,'budget':999999}
        with self.assertRaises(ValueError):self.remember(job,expected=invented)
        case=self.remember(job)
        self.assertEqual(self.remember(job)['id'],case['id'])
        changed={**EXPECTED,'needs_review':True}
        with self.assertRaises(ValueError):self.remember(job,expected=changed)
        with self.assertRaises(ValueError):retire(self.store,str(self.root),case['id'],False)
        retire(self.store,str(self.root),case['id'],True)
        self.assertEqual(list_cases(self.store,str(self.root)),[])
        self.assertNotEqual(self.remember(job,expected=changed)['id'],case['id'])

    def test_persistence_isolation_and_frozen_snapshot_retirement(self):
        job=self.store.create(self.spec());case=self.remember(job)
        old=self.directory/'old';old.mkdir();meta=freeze(old,list_cases(self.store,str(self.root)))
        self.assertEqual(meta['case_count'],13);self.assertEqual(meta['memory_ids'],[case['id']])
        self.store.close();self.store=BuildStore(self.directory/'data',self.workspace)
        self.assertEqual(list_cases(self.store,str(self.root))[0]['id'],case['id'])
        (self.directory/'outside').mkdir()
        with self.assertRaises(ValueError):list_cases(self.store,str(self.directory/'outside'))
        retire(self.store,str(self.root),case['id'],True)
        frozen,_=load(old,meta);self.assertEqual(len(frozen['cases']),13)
        new=self.directory/'new';new.mkdir();self.assertEqual(freeze(new,list_cases(self.store,str(self.root)))['case_count'],12)
        from store import Store
        other=self.directory/'other';fixture(other);workspace=Store(self.directory/'other-data',[other])
        self.store.close();restricted=BuildStore(self.directory/'data',workspace)
        try:
            self.assertEqual(list_cases(restricted,str(other)),[])
            with self.assertRaises(ValueError):restricted.get(job['id'])
            with self.assertRaises(KeyError):retire(restricted,str(other),case['id'],True)
        finally:restricted.close();workspace.close()
        self.store=BuildStore(self.directory/'data',self.workspace)

    def test_bundled_case_is_not_double_counted_and_case_limit_is_bounded(self):
        job=self.store.create(self.spec());base=json.loads(PACK.read_text())['cases'][0]
        self.remember(job,body=base['body'],expected=base['expected'])
        target=self.directory/'frozen';target.mkdir()
        self.assertEqual(freeze(target,list_cases(self.store,str(self.root)))['case_count'],12)
        for i in range(3):self.remember(job,body=BODY+' Sample '+str(i))
        with self.assertRaises(ValueError):self.remember(job,body=BODY+' fifth')

    def test_authenticated_api_rejects_implicit_approval_and_persists_audit(self):
        from backend.app import create_app
        from fastapi.testclient import TestClient
        controller=self.controller(lambda *_:None);job=self.store.create(self.spec());id=job['id']
        directory=self.store.directory/id;directory.mkdir();meta=freeze(directory)
        self.store.update(id,'needs_review',verification_pack=meta)
        # Audit route only selects the rules actually used in this run.
        with self.store.connect() as db:
            spec=self.spec();spec['checks']=[{'kind':'creator_offer','rule':rule} for rule in RULES]
            db.execute('UPDATE builds SET spec=? WHERE id=?',(json.dumps(spec),id))
        headers={'Authorization':'Bearer '+'x'*40}
        body={'body':BODY,'expected':EXPECTED,'reason':'A controlled regression case.','synthetic':True,'approved':False}
        with TestClient(create_app(self.workspace,'x'*40,controller),base_url='http://127.0.0.1') as client:
            route='/builds/'+id+'/corrections'
            self.assertEqual(client.post(route,json=body).status_code,401)
            self.assertEqual(client.post(route,json=body,headers=headers).status_code,400)
            body['approved']=True
            self.assertEqual(client.post(route,json=body,headers=headers).status_code,200)
            self.assertEqual(client.get('/regressions',params={'root':str(self.root)},headers=headers).json()['cases'][0]['body'],BODY)
            self.assertEqual(client.post('/builds/'+id+'/audit',headers=headers).json()['status'],'passed')
        self.assertEqual(self.store.get(id)['payload']['check_audit']['pack_sha256'],meta['sha256'])
        self.assertEqual(load(directory,meta)[0]['cases'][-1]['id'],'conflicting-budget')

    def test_nonfinite_unbounded_or_unsupported_expected_fields_are_rejected(self):
        valid={'body':BODY,'expected':EXPECTED,'reason':'A correction.','synthetic':True,'approved':True}
        for update in [{'budget':float('nan')},{'budget':True},{'currency':'dollars'},{'deadline':'tomorrow'},{'deliverables':['x'*101]}]:
            with self.assertRaises(ValueError):RememberCorrection.model_validate({**valid,'expected':{**EXPECTED,**update}})

    def test_protected_output_cap_accepts_large_json_and_marks_truncation(self):
        import sys,threading,time
        controller=self.controller(lambda *_:None);job=self.store.create(self.spec())
        directory=self.store.directory/job['id'];directory.mkdir();(directory/'tmp').mkdir();worktree=directory/'worktree';worktree.mkdir()
        command=[sys.executable,'-c',"import json;print(json.dumps({'text':'a'*40000}))"]
        code,text=controller._process(job['id'],command,worktree,'',threading.Event(),time.monotonic()+5,output_limit=128000)
        self.assertEqual(code,0);self.assertEqual(len(json.loads(text)['text']),40000)
        _,text=controller._process(job['id'],command,worktree,'',threading.Event(),time.monotonic()+5)
        self.assertIn('[output truncated]',text)

    def test_large_decimal_budgets_are_grounded_without_rounding(self):
        job=self.store.create(self.spec())
        expected={**EXPECTED,'budget':165000.55}
        saved=self.remember(job,body=BODY.replace('1650','165,000.55'),expected=expected)
        self.assertEqual(saved['expected']['budget'],165000.55)

    def test_audit_preserves_blocked_checks_for_tampered_frozen_inputs(self):
        import os,threading,time
        from backend.creator_checks import checks
        controller=self.controller(lambda *_:None);job=self.store.create(self.spec());id=job['id']
        directory=self.store.directory/id;directory.mkdir();worktree=directory/'worktree';worktree.mkdir();tmp=directory/'tmp';tmp.mkdir()
        meta=freeze(directory);self.store.update(id,verification_pack=meta)
        inputs=directory/'verification/inputs.json';os.chmod(inputs,0o600);inputs.write_text('[]')
        result=controller._checks(id,{'root':str(self.root),'checks':checks()},worktree,tmp,threading.Event(),time.monotonic()+5)
        self.assertTrue(all(item['status']=='blocked' for item in result))
        self.assertEqual(self.store.get(id)['payload']['check_audit']['status'],'unavailable')
