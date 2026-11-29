from pathlib import Path
from backend.projects import create,register
from test_builds import BuildFixture
from store import Store

class ProjectActionTests(BuildFixture):
    def test_creation_requires_approval_preserves_existing_files_and_registers_clean_checkpoint(self):
        root=self.directory/'New Project'
        with self.assertRaises(ValueError):create(self.workspace,str(root),False)
        self.assertFalse(root.exists())
        result=create(self.workspace,str(root),True)
        self.assertEqual(result['root'],str(root.resolve()))
        from backend.projects import git
        self.assertEqual(git(root,'status','--porcelain').stdout,'')
        self.assertEqual(git(root,'rev-parse','--verify','HEAD').returncode,0)
        before=(root/'README.md').read_text()
        with self.assertRaises(ValueError):create(self.workspace,str(root),True)
        self.assertEqual((root/'README.md').read_text(),before)
    def test_registered_roots_survive_restart_without_auto_adding_ancestor_or_sibling(self):
        root=self.directory/'new';create(self.workspace,str(root),True)
        other=Store(self.directory/'data',[self.root])
        try:
            self.assertEqual(other.root(str(root)),str(root.resolve()))
            with self.assertRaises(ValueError):other.root(str(self.directory))
            nested=root/'child';nested.mkdir()
            with self.assertRaises(ValueError):register(other,str(nested),True)
        finally:other.close()
    def test_chat_preview_does_not_register_a_root_or_resume_a_thread(self):
        from unittest.mock import patch
        from contextlib import nullcontext
        from backend.projects import chat_preview
        calls=[];root=str(self.root.resolve())
        class RPC:
            def call(self,method,params):
                calls.append(method);return {'thread':{'id':params['threadId'],'name':'Fictional chat','cwd':root}}
        id='00000000-0000-4000-8000-000000000001'
        with patch('backend.chat_context.local_history',return_value=nullcontext(RPC())):
            result=chat_preview('fake',id)
        self.assertTrue(result['ready']);self.assertEqual(calls,['thread/read'])
        with self.workspace.connect() as db:self.assertEqual(db.execute('SELECT count(*) FROM explicit_roots').fetchone()[0],0)
