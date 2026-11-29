from pathlib import Path
from backend.builds import BuildController
from backend.project_versions import latest,resolve
from backend.build_api import StartBuild
from test_builds import BuildFixture,wait,fixture

class ProjectVersionTests(BuildFixture):
    def first(self):
        def worker(p,r,t,s):(r/'result.txt').write_text('first improvement');return {'status':'completed','summary':'First result','question':''}
        c=self.controller(worker);job=c.start(self.spec(checks=[{'kind':'file_contains','label':'Result','path':'result.txt','text':'improvement'}]))
        return c,wait(c,job['id'])
    def test_continuation_keeps_previous_improvements_and_both_sources_unchanged(self):
        c,parent=self.first();version=latest(self.store,str(self.root))['latest']
        def worker(p,r,t,s):
            self.assertIn('previous saved result',p);self.assertEqual((r/'result.txt').read_text(),'first improvement')
            (r/'result.txt').write_text('first improvement plus second');return {'status':'completed','summary':'Second result','question':''}
        child_controller=self.controller(worker)
        child=wait(child_controller,child_controller.start(self.spec(base_build_id=parent['id'],base_stamp=version['stamp'],checks=[{'kind':'file_contains','label':'Cumulative output','path':'result.txt','text':'first improvement plus second'}]))['id'])
        self.assertEqual(child['state'],'needs_review');self.assertEqual(child['payload']['parent_build_id'],parent['id'])
        self.assertEqual((Path(parent['payload']['worktree'])/'result.txt').read_text(),'first improvement');self.assertFalse((self.root/'result.txt').exists())
        self.assertEqual(latest(self.store,str(self.root))['latest']['id'],child['id'])
    def test_changed_result_requires_refresh_before_another_worker_can_start(self):
        c,parent=self.first();version=latest(self.store,str(self.root))['latest']
        (Path(parent['payload']['worktree'])/'result.txt').write_text('user edited the saved result')
        with self.assertRaisesRegex(ValueError,'changed after selection'):c.start(self.spec(base_build_id=parent['id'],base_stamp=version['stamp']))
    def test_missing_latest_never_silently_falls_back_to_project_or_an_older_result(self):
        c,parent=self.first();self.store.update(parent['id'],worktree=str(self.directory/'missing'))
        info=latest(self.store,str(self.root));self.assertTrue(info['unavailable']);self.assertIsNone(info['latest'])
    def test_other_project_and_arbitrary_worktree_paths_are_rejected(self):
        c,parent=self.first();other=self.directory/'other';fixture(other);self.workspace.roots.add(str(other.resolve()))
        with self.assertRaisesRegex(ValueError,'different project'):resolve(self.store,str(other),parent['id'])
        self.store.update(parent['id'],worktree=str(self.root))
        with self.assertRaisesRegex(ValueError,'unavailable'):resolve(self.store,str(self.root),parent['id'])
    def test_source_changes_are_not_mixed_into_a_selected_saved_result(self):
        c,parent=self.first();version=latest(self.store,str(self.root))['latest'];(self.root/'README.md').write_text('New outside edit')
        def worker(p,r,t,s):
            self.assertIn('disposable',(r/'README.md').read_text());(r/'result.txt').write_text('ready')
            return {'status':'completed','summary':'Continued saved result','question':''}
        child_controller=self.controller(worker);child=wait(child_controller,child_controller.start(self.spec(base_build_id=parent['id'],base_stamp=version['stamp']))['id'])
        self.assertEqual(child['state'],'needs_review');self.assertEqual((self.root/'README.md').read_text(),'New outside edit')
    def test_new_goal_and_check_results_are_not_inherited_as_verified(self):
        c,parent=self.first();version=latest(self.store,str(self.root))['latest']
        def worker(p,r,t,s):(r/'result.txt').write_text('ready');return {'status':'completed','summary':'Ready','question':''}
        child_controller=self.controller(worker);child=wait(child_controller,child_controller.start(self.spec(base_build_id=parent['id'],base_stamp=version['stamp'],acceptance_criteria=['A new separately approved outcome']))['id'])
        self.assertEqual(child['payload']['criteria'][0]['status'],'pending');self.assertEqual(child['payload']['criteria'][0]['text'],'A new separately approved outcome')
    def test_version_id_and_stamp_must_be_approved_together(self):
        with self.assertRaises(ValueError):self.spec(base_build_id='example')
        with self.assertRaises(ValueError):self.spec(base_stamp='a'*64)
        with self.assertRaises(ValueError):self.spec(base_build_id='example',base_stamp='a'*64,checkpoint_on_start=True)

    def test_starting_versions_survive_service_restart(self):
        from backend.builds import BuildStore
        c,parent=self.first();c.close();self.store.close();self.store=BuildStore(self.directory/'data',self.workspace)
        version=latest(self.store,str(self.root))['latest'];self.assertEqual(version['id'],parent['id'])
    def test_api_discovers_checks_in_saved_result_instead_of_original_folder(self):
        from fastapi.testclient import TestClient
        from backend.app import create_app
        c,parent=self.first();result=Path(parent['payload']['worktree'])
        (result/'tests').mkdir();(result/'tests/test_saved.py').write_text('import unittest\nclass Saved(unittest.TestCase):\n def test_saved(self): self.assertTrue(True)\n')
        version=latest(self.store,str(self.root))['latest']
        with TestClient(create_app(self.workspace,'x'*40,c),base_url='http://127.0.0.1') as client:
            headers={'Authorization':'Bearer '+'x'*40}
            info=client.get('/projects/versions',params={'root':str(self.root)},headers=headers)
            self.assertEqual(info.status_code,200);self.assertEqual(info.json()['latest']['id'],parent['id'])
            response=client.get('/builds/suggestions',params={'root':str(self.root),'base_build_id':parent['id'],'base_stamp':version['stamp']},headers=headers)
            self.assertEqual(response.status_code,200);self.assertTrue(response.json()['ready'])
            self.assertTrue(response.json()['suggestions']);self.assertFalse((self.root/'tests').exists())
    def test_partial_saved_result_is_recoverable_without_silently_using_an_older_one(self):
        c,parent=self.first();self.store.update(parent['id'],'failed',message='Worker stopped after saving partial changes.')
        info=latest(self.store,str(self.root));self.assertEqual(info['latest']['id'],parent['id']);self.assertEqual(info['latest']['state'],'failed')
