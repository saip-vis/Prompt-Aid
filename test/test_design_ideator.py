import json
import threading
import time
from pathlib import Path
from unittest.mock import patch
from backend.builds import BuildController
from backend.design_ideator import ideate,public_url,skill_catalog
from test_builds import BuildFixture,wait
from test_improvement_sessions import assessment


def brief():return {'direction':'Calm editorial hierarchy with one blue action accent.','rationale':'Preserve the product while clarifying its primary task.',
    'priorities':['Use a consistent spacing scale.','Keep keyboard focus visible.'],'skills':[],
    'sources':[{'title':'WCAG','url':'https://www.w3.org/WAI/standards-guidelines/wcag/','takeaway':'Keep contrast and focus visible.'}],
    'limitations':'File review only; no rendered visual verification.'}

class DesignIdeatorTests(BuildFixture):
    def make_controller(self,ideator,worker=None,evaluator=None):
        c=BuildController(self.store,ideator_factory=ideator,worker_factory=worker,evaluator_factory=evaluator);self.controllers.append(c);return c
    def test_automatic_direction_reaches_builder_and_evaluator_without_approval_pause(self):
        roles=[]
        def research(prompt,root,stop):
            roles.append('ideator');self.assertIn('no intermediate design approval',prompt);return brief()
        def worker(prompt,root,turn,stop):
            roles.append('builder');self.assertIn(brief()['direction'],prompt);(root/'result.txt').write_text('ready')
            return {'status':'completed','summary':'Improved hierarchy','question':''}
        def evaluator(prompt,root,turn,stop):
            roles.append('evaluator');self.assertIn(brief()['direction'],prompt);return assessment('complete' if turn else 'improve')
        c=self.make_controller(research,worker,evaluator);job=c.start(self.spec(timed_improvement=True,focus='ui'))
        result=wait(c,job['id']);self.assertEqual(result['state'],'needs_review')
        self.assertEqual(roles,['ideator','evaluator','builder','evaluator']);self.assertEqual(result['payload']['design_brief']['status'],'ready')
        self.assertFalse((self.root/'result.txt').exists());self.assertTrue(all(x['status']=='pending' for x in result['payload']['criteria']))
    def test_unavailable_research_falls_back_and_does_not_repeat_on_resume(self):
        calls=[]
        def research(*_):calls.append(1);raise InterruptedError('Research time budget exhausted.')
        c=self.make_controller(research);job=self.store.create(self.spec(timed_improvement=True));root=self.root;tmp=self.directory/'tmp';tmp.mkdir()
        ideate(c,job['id'],job['spec'],root,tmp,threading.Event(),time.monotonic()+30)
        ideate(c,job['id'],job['spec'],root,tmp,threading.Event(),time.monotonic()+30)
        result=self.store.get(job['id'])['payload']['design_brief'];self.assertEqual(result['status'],'fallback');self.assertEqual(calls,[1]);self.assertEqual(result['sources'],[])
    def test_stop_and_modified_files_cannot_silently_fall_through_to_builder(self):
        stop=threading.Event()
        def research(*_):stop.set();return brief()
        c=self.make_controller(research);job=self.store.create(self.spec());tmp=self.directory/'tmp';tmp.mkdir()
        with self.assertRaises(InterruptedError):ideate(c,job['id'],job['spec'],self.root,tmp,stop,time.monotonic()+30)
        def mutate(*_):(self.root/'README.md').write_text('changed');return brief()
        c.ideator_factory=mutate
        with self.assertRaises(ValueError):ideate(c,job['id'],job['spec'],self.root,tmp,threading.Event(),time.monotonic()+30)
    def test_unsafe_references_and_uninstalled_skills_fall_back(self):
        c=self.make_controller(lambda *_:{**brief(),'skills':['../../other']});job=self.store.create(self.spec());tmp=self.directory/'tmp';tmp.mkdir()
        ideate(c,job['id'],job['spec'],self.root,tmp,threading.Event(),time.monotonic()+30)
        self.assertEqual(self.store.get(job['id'])['payload']['design_brief']['status'],'fallback')
        for url in ['file:///etc/passwd','http://example.com','https://127.0.0.1/x','https://user:pass@example.com','https://foo.local','https://[::1]/','https://example.com:8080/']:
            self.assertFalse(public_url(url),url)
        self.assertTrue(public_url('https://www.w3.org/WAI/'))
    def test_skill_files_are_local_bounded_and_symlinks_are_excluded(self):
        base=self.directory/'skills';folder=base/'unslop';folder.mkdir(parents=True);(folder/'SKILL.md').write_text('Design guidance')
        refs=folder/'references';refs.mkdir();(refs/'spacing.md').write_text('Use consistent spacing');(refs/'secret.md').symlink_to(self.root/'README.md')
        catalog=skill_catalog(base);self.assertEqual(len(catalog['unslop']),2)
        (folder/'SKILL.md').unlink();(folder/'SKILL.md').symlink_to(self.root/'README.md');self.assertEqual(skill_catalog(base),{})
    def test_web_access_is_explicit_and_only_enabled_for_research(self):
        c=self.make_controller(lambda *_:brief());root=self.root;tmp=self.directory/'tmp'
        args=(root,root,tmp,tmp/'report',tmp/'schema')
        self.assertIn('web_search="disabled"',c._worker_command(*args))
        self.assertIn('web_search="live"',c._worker_command(*args,read_only=True,web_search=True))
    def test_disabled_research_never_calls_ideator(self):
        def worker(p,r,t,s):(r/'result.txt').write_text('ready');return {'status':'completed','summary':'Ready','question':''}
        c=self.make_controller(lambda *_:self.fail('Disabled ideation'),worker,lambda p,r,t,s:assessment('complete' if t else 'improve'))
        job=c.start(self.spec(timed_improvement=True,focus='ui',design_research=False));self.assertEqual(wait(c,job['id'])['state'],'needs_review')
    def test_web_activity_is_bounded_and_stored_only_for_ideator(self):
        c=self.make_controller(lambda *_:brief());job=self.store.create(self.spec());event={'type':'item.completed','item':{'type':'web_search','query':'accessible dashboard design','status':'completed'}}
        c._record_worker(job['id'],event);self.assertNotIn('research_activity',self.store.get(job['id'])['payload'])
        self.store.update(job['id'],agent_role='ideator')
        for _ in range(12):c._record_worker(job['id'],event)
        self.assertEqual(len(self.store.get(job['id'])['payload']['research_activity']),8)
    def test_unobserved_web_claims_are_omitted_and_research_has_a_subdeadline(self):
        c=self.make_controller(None);job=self.store.create(self.spec());tmp=self.directory/'tmp';tmp.mkdir();deadline=time.monotonic()+120
        def process(id,command,cwd,prompt,stop,research_deadline,json_events):
            self.assertLess(research_deadline,deadline-60)
            (cwd.parent/'design-brief.json').write_text(json.dumps(brief()))
            return 0,''
        c._process=process
        ideate(c,job['id'],job['spec'],self.root,tmp,threading.Event(),deadline)
        result=self.store.get(job['id'])['payload']['design_brief'];self.assertEqual(result['sources'],[])
        self.assertFalse(result['research_observed']);self.assertIn('No web tool activity',result['limitations'])
