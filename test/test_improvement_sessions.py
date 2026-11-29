import threading
import time
from pathlib import Path
from backend.builds import BuildController
from backend.build_api import StartBuild
from test_builds import BuildFixture,wait


def assessment(decision='improve',new_feature=False):
    return {'decision':decision,'summary':'Inspect the current implementation and preserve the approved behavior.',
            'next_prompt':'Make one focused improvement to result.txt.','focus':'reliability','requires_new_feature':new_feature,
            'evidence':[{'path':'README.md','observation':'The project documents a required output.'}]}

class ImprovementTests(BuildFixture):
    def controller_with_roles(self,worker,evaluator):
        controller=BuildController(self.store,worker_factory=worker,evaluator_factory=evaluator);self.controllers.append(controller);return controller
    def timed_spec(self,**updates):return self.spec(timed_improvement=True,max_turns=4,focus='reliability',**updates)
    def test_roles_cycle_after_passing_checks_then_finish_early_with_human_review_pending(self):
        roles=[];evaluations=[]
        def builder(prompt,root,turn,stop):
            roles.append('builder');self.assertIn('ONE focused improvement',prompt)
            (root/'result.txt').write_text('ready '+str(turn))
            return {'status':'completed','summary':'Changed the output.','question':''}
        def evaluator(prompt,root,turn,stop):
            roles.append('evaluator');evaluations.append(turn)
            return assessment('complete' if turn==2 else 'improve')
        controller=self.controller_with_roles(builder,evaluator);job=controller.start(self.timed_spec());result=wait(controller,job['id'])
        self.assertEqual(roles,['evaluator','builder','evaluator','builder','evaluator'])
        self.assertEqual(result['state'],'needs_review');self.assertEqual(result['payload']['turn'],2)
        self.assertTrue(all(c['passed'] for c in result['payload']['checks']))
        self.assertTrue(all(c['status']=='pending' for c in result['payload']['criteria']))
        self.assertFalse((self.root/'result.txt').exists());self.assertGreater(result['payload']['remaining_seconds'],0)
    def test_evaluator_scope_expansion_pauses_before_any_builder(self):
        controller=self.controller_with_roles(lambda *_:self.fail('Unapproved builder'),lambda *_:assessment(new_feature=True))
        job=controller.start(self.timed_spec());result=wait(controller,job['id'])
        self.assertEqual(result['state'],'needs_input');self.assertEqual(result['payload']['turn'],0)
    def test_evaluator_cannot_change_files_or_claim_evidence_outside_project(self):
        def evaluator(prompt,root,turn,stop):
            (root/'README.md').write_text('tampered');return assessment()
        controller=self.controller_with_roles(lambda *_:self.fail('Must not build'),evaluator)
        job=controller.start(self.timed_spec());self.assertEqual(wait(controller,job['id'])['state'],'failed')
        self.assertIn('disposable',(self.root/'README.md').read_text())
        controller=self.controller_with_roles(lambda *_:self.fail('Must not build'),lambda *_:{**assessment(),'evidence':[{'path':'../secret','observation':'Invalid source'}]})
        job=controller.start(self.timed_spec());self.assertEqual(wait(controller,job['id'])['state'],'failed')
    def test_no_change_stalls_instead_of_spending_all_cycles(self):
        controller=self.controller_with_roles(lambda *_:{'status':'completed','summary':'No edits','question':''},lambda *_:assessment())
        job=controller.start(self.timed_spec());result=wait(controller,job['id'])
        self.assertEqual(result['state'],'needs_input');self.assertEqual(result['payload']['turn'],1)
        self.assertIn('No new file changes',result['payload']['message'])
    def test_deadline_prevents_checks_and_more_agent_calls_after_budget(self):
        calls=[];offset=[0];real_clock=time.monotonic
        def worker(prompt,root,turn,stop):
            calls.append('builder');offset[0]=100;(root/'result.txt').write_text('ready')
            return {'status':'completed','summary':'Changed output','question':''}
        def evaluator(*_):calls.append('evaluator');return assessment()
        controller=self.controller_with_roles(worker,evaluator);job=self.store.create(self.timed_spec())
        from unittest.mock import patch
        with patch('backend.builds.time.monotonic',side_effect=lambda:real_clock()+offset[0]):
            controller._run(job['id'],threading.Event(),seconds=30)
        result=self.store.get(job['id']);self.assertEqual(result['state'],'budget_exhausted')
        self.assertEqual(calls,['evaluator','builder']);self.assertEqual(result['payload']['checks'],[])
        self.assertEqual(result['payload']['remaining_seconds'],0)
        self.assertEqual(result['payload']['stop_reason'],'time_limit')
    def test_pause_resume_retains_only_remaining_time_and_same_worktree(self):
        entered=threading.Event()
        def worker(prompt,root,turn,stop):
            if turn==1:entered.set();stop.wait(3)
            else:(root/'result.txt').write_text('ready')
            return {'status':'completed','summary':'Work retained','question':''}
        controller=self.controller_with_roles(worker,lambda p,r,t,s:assessment('complete' if t>=2 else 'improve'))
        job=controller.start(self.timed_spec());self.assertTrue(entered.wait(3));controller.pause(job['id'])
        paused=wait(controller,job['id']);remaining=paused['payload']['remaining_seconds']
        self.assertEqual(paused['state'],'needs_input');self.assertLess(remaining,30)
        controller.resume(job['id'],'Continue the approved work.',600);final=wait(controller,job['id'])
        self.assertEqual(final['state'],'needs_review');self.assertEqual(final['payload']['worktree'],paused['payload']['worktree'])
        self.assertLess(final['payload']['remaining_seconds'],remaining)
    def test_empty_checks_are_only_allowed_in_explicit_timed_mode_and_are_not_verified(self):
        with self.assertRaises(ValueError):self.spec(checks=[])
        def worker(p,root,t,s):(root/'new.txt').write_text('changed');return {'status':'completed','summary':'Created output','question':''}
        controller=self.controller_with_roles(worker,lambda p,r,t,s:assessment('complete' if t else 'improve'))
        job=controller.start(self.timed_spec(checks=[]));result=wait(controller,job['id'])
        self.assertEqual(result['state'],'needs_review');self.assertEqual(result['payload']['checks'],[])
        with self.assertRaises(ValueError):controller.attest(job['id'],0,'I checked this.')
    def test_evaluator_profile_is_read_only_while_builder_retains_worktree_write(self):
        controller=self.controller_with_roles(lambda *_:None,lambda *_:None)
        worktree=self.directory/'worktree';tmp=self.directory/'tmp'
        read=controller._profile(worktree,self.root,tmp,read_only=True)[1]
        write=controller._profile(worktree,self.root,tmp)[1]
        self.assertIn('"'+str(worktree)+'"="read"',read)
        self.assertIn('"'+str(worktree)+'"="write"',write)

    def test_workspace_level_evidence_is_valid_without_allowing_parent_traversal(self):
        def worker(p,root,t,s):(root/'result.txt').write_text('ready');return {'status':'completed','summary':'Changed output','question':''}
        def evaluator(p,root,t,s):return {**assessment('complete' if t else 'improve'),'evidence':[{'path':'.','observation':'The workspace lacks the expected module.'}]}
        controller=self.controller_with_roles(worker,evaluator);job=controller.start(self.timed_spec())
        self.assertEqual(wait(controller,job['id'])['state'],'needs_review')

    def test_stopping_a_paused_session_ends_it_without_resuming(self):
        entered=threading.Event()
        def worker(p,r,t,s):
            entered.set();s.wait(3)
            return {'status':'completed','summary':'Paused','question':''}
        controller=self.controller_with_roles(worker,lambda *_:assessment())
        job=controller.start(self.timed_spec());self.assertTrue(entered.wait(3));controller.pause(job['id'])
        self.assertEqual(wait(controller,job['id'])['state'],'needs_input')
        stopped=controller.stop(job['id']);self.assertEqual(stopped['state'],'stopped');self.assertFalse(stopped['payload']['pause_requested'])
        with self.assertRaises(ValueError):controller.resume(job['id'],'Continue',600)

    def test_crash_recovery_does_not_reset_elapsed_budget(self):
        from backend.builds import BuildStore
        job=self.store.create(self.timed_spec())
        self.store.update(job['id'],'working',deadline_epoch=time.time()-1,remaining_seconds=30)
        self.store.close();self.store=BuildStore(self.directory/'data',self.workspace)
        recovered=self.store.get(job['id']);self.assertEqual(recovered['state'],'needs_input')
        self.assertEqual(recovered['payload']['remaining_seconds'],0);self.assertIsNone(recovered['payload']['deadline_epoch'])
