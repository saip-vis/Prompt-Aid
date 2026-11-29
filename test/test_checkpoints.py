import subprocess
from pathlib import Path
from backend.checkpoints import create,readiness,run
from test_builds import BuildFixture,wait

class CheckpointTests(BuildFixture):
    def test_snapshot_preserves_branch_index_and_working_files_including_partial_staging(self):
        (self.root/'README.md').write_text('staged version\n');run(self.root,'add','README.md')
        (self.root/'README.md').write_text('current unsaved version\n');(self.root/'new.txt').write_text('new content')
        (self.root/'.gitignore').write_text('private.env\n');(self.root/'private.env').write_text('ignored fixture')
        head=run(self.root,'rev-parse','HEAD').stdout;index=run(self.root,'show',':README.md').stdout;status=run(self.root,'status','--porcelain').stdout
        commit,ref=create(self.root,self.directory/'checkpoint','test-one')
        self.assertEqual(run(self.root,'rev-parse','HEAD').stdout,head);self.assertEqual(run(self.root,'show',':README.md').stdout,index)
        self.assertEqual(run(self.root,'status','--porcelain').stdout,status)
        self.assertEqual(run(self.root,'show',commit+':README.md').stdout,b'current unsaved version\n')
        self.assertEqual(run(self.root,'show',commit+':new.txt').stdout,b'new content')
        self.assertNotEqual(run(self.root,'cat-file','-e',commit+':private.env',check=False).returncode,0)
        self.assertEqual(run(self.root,'rev-parse',ref).stdout.decode().strip(),commit)
    def test_dirty_project_can_start_only_with_explicit_checkpoint_and_worker_sees_snapshot(self):
        (self.root/'README.md').write_text('current project\n');(self.root/'new.txt').write_text('include me')
        original=run(self.root,'status','--porcelain').stdout
        def worker(p,root,t,s):
            self.assertEqual((root/'README.md').read_text(),'current project\n');self.assertEqual((root/'new.txt').read_text(),'include me')
            (root/'result.txt').write_text('ready');return {'status':'completed','summary':'Ready','question':''}
        c=self.controller(worker)
        with self.assertRaises(ValueError):c.start(self.spec())
        result=wait(c,c.start(self.spec(checkpoint_on_start=True))['id'])
        self.assertEqual(result['state'],'needs_review');self.assertTrue(result['payload']['checkpoint_ref'].startswith('refs/prompt-aid/checkpoints/'))
        self.assertEqual(run(self.root,'status','--porcelain').stdout,original);self.assertFalse((self.root/'result.txt').exists())
    def test_readiness_distinguishes_dirty_clean_and_nonroot_projects(self):
        self.assertTrue(readiness(self.root)['ready']);self.assertFalse(readiness(self.root)['checkpoint_available'])
        (self.root/'new.txt').write_text('new');self.assertTrue(readiness(self.root)['checkpoint_available'])
        child=self.root/'child';child.mkdir();self.assertFalse(readiness(child)['checkpoint_available'])
    def test_unborn_repository_gets_private_checkpoint_without_moving_source_head(self):
        root=self.directory/'new-project';root.mkdir();subprocess.run(['git','init','-q',str(root)],check=True);(root/'index.html').write_text('<h1>Hello</h1>')
        self.assertTrue(readiness(root)['checkpoint_available']);commit,_=create(root,self.directory/'checkpoint','new-project')
        self.assertNotEqual(run(root,'rev-parse','--verify','HEAD',check=False).returncode,0)
        self.assertEqual(run(root,'show',commit+':index.html').stdout,b'<h1>Hello</h1>')
    def test_conflicted_index_is_never_modified(self):
        blob=run(self.root,'hash-object','-w','--stdin',input=b'conflict fixture').stdout.decode().strip()
        run(self.root,'update-index','--index-info',input=('0 '+'0'*40+'\tREADME.md\n100644 '+blob+' 1\tREADME.md\n100644 '+blob+' 2\tREADME.md\n100644 '+blob+' 3\tREADME.md\n').encode())
        before=run(self.root,'ls-files','-u').stdout
        self.assertFalse(readiness(self.root)['checkpoint_available'])
        with self.assertRaises(ValueError):create(self.root,self.directory/'checkpoint','conflict')
        self.assertEqual(run(self.root,'ls-files','-u').stdout,before)
    def test_checkpoint_commands_obey_session_deadline(self):
        import time
        started=time.monotonic()
        with self.assertRaises(InterruptedError):
            run(self.root,'-c','alias.pause=!sleep 5','pause',deadline=started+.15)
        self.assertLess(time.monotonic()-started,3)
    def test_parent_workspace_with_nested_repository_is_not_a_build_target(self):
        nested=self.root/'actual-project';nested.mkdir();subprocess.run(['git','init','-q',str(nested)],check=True)
        state=readiness(self.root);self.assertFalse(state['checkpoint_available']);self.assertIn('actual-project',state['readiness_message'])
        with self.assertRaisesRegex(ValueError,'Choose the specific project'):create(self.root,self.directory/'checkpoint','nested-parent')

    def test_saved_limit_reason_distinguishes_cycle_cap_and_clock_deadline(self):
        from backend.build_evidence import outcome,limit_reason
        cycle={'state':'budget_exhausted','spec':{'max_turns':6},'payload':{'turn':6,'remaining_seconds':526,'message':'Turn budget reached.','checks':[]}}
        self.assertEqual(limit_reason(cycle),'cycle_limit');self.assertEqual(outcome(cycle)['title'],'Cycle limit reached')
        clock={**cycle,'payload':{**cycle['payload'],'message':'Time budget exhausted.','remaining_seconds':0,'stop_reason':'time_limit'}}
        self.assertEqual(limit_reason(clock),'time_limit');self.assertEqual(outcome(clock)['title'],'Time limit reached')
