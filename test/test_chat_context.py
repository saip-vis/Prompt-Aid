import json
from pathlib import Path
import shutil
import sys
import tempfile
import threading
import time
from unittest.mock import patch
from backend.chat_context import thread_id,import_context,UnsupportedMethod,ReadOnlyRPC,local_history
from test_builds import BuildFixture,wait

ID='00000000-0000-4000-8000-000000000001'

def user(text):return {'type':'userMessage','content':[{'type':'text','text':text}]}
def assistant(text):return {'type':'agentMessage','text':text}

class FakeRPC:
    def __init__(self,root,pages=None,fallback=False):self.root=str(root);self.calls=[];self.pages=pages or [{'data':[{'item':assistant('Keep the existing design.')},{'item':user('Improve search.')}],'nextCursor':None}];self.fallback=fallback
    def call(self,method,params):
        self.calls.append((method,params))
        if method=='thread/read':return {'thread':{'id':ID,'name':'Search improvements','cwd':self.root}}
        if method=='thread/items/list':
            if self.fallback:raise UnsupportedMethod()
            return self.pages.pop(0)
        if method=='thread/turns/list':return {'data':[{'items':[user('Improve search.'),assistant('Keep the existing design.')]}],'nextCursor':'older'}
        raise AssertionError('Write/action method attempted: '+method)

class ChatContextTests(BuildFixture):
    def test_reference_parser_never_fetches_arbitrary_urls(self):
        for ref in [ID,'codex://threads/'+ID,'https://chatgpt.com/codex/threads/'+ID]:self.assertEqual(thread_id(ref),ID)
        for ref in ['https://evil.example/'+ID,'file:///etc/passwd','codex://threads/'+ID+'?token=secret','https://chatgpt.com/codex/tasks/task_123','not a link']:
            with self.assertRaises(ValueError):thread_id(ref)

    def test_same_project_history_is_chronological_and_excludes_tool_reasoning_attachments(self):
        rpc=FakeRPC(self.root,pages=[{'data':[{'item':assistant('Done')},{'item':{'type':'reasoning','text':'private thinking'}},{'item':{'type':'commandExecution','aggregatedOutput':'secret tool result'}},{'item':{'type':'userMessage','content':[{'type':'image','url':'secret-image'},{'type':'text','text':'Fix search'}]}}],'nextCursor':None}])
        result=import_context(self.workspace,str(self.root),'codex://threads/'+ID,rpc)
        self.assertEqual(result['context'],'User:\nFix search\n\nAssistant:\nDone')
        self.assertFalse(result['partial']);self.assertFalse(result['reference_only'])
        self.assertEqual([method for method,_ in rpc.calls],['thread/read','thread/items/list'])

    def test_foreign_project_is_checked_before_messages_and_reference_opt_in_reads_no_files(self):
        other=self.directory/'different';other.mkdir();rpc=FakeRPC(other)
        with self.assertRaises(ValueError):import_context(self.workspace,str(self.root),ID,rpc)
        self.assertEqual(len(rpc.calls),1)
        rpc=FakeRPC(other);result=import_context(self.workspace,str(self.root),ID,rpc,True)
        self.assertTrue(result['reference_only']);self.assertEqual(result['root'],str(self.root.resolve()));self.assertEqual(result['source_root'],str(other))
        with self.assertRaises(ValueError):import_context(self.workspace,str(other),ID,FakeRPC(other),True)

    def test_pagination_fallback_bounds_and_disclosure_are_honest(self):
        result=import_context(self.workspace,str(self.root),ID,FakeRPC(self.root,fallback=True))
        self.assertEqual(result['context'],'User:\nImprove search.\n\nAssistant:\nKeep the existing design.');self.assertTrue(result['partial'])
        pages=[{'data':[{'item':assistant('x'*7000)} for _ in range(50)],'nextCursor':'older'} for _ in range(4)]
        result=import_context(self.workspace,str(self.root),ID,FakeRPC(self.root,pages))
        self.assertLessEqual(len(result['context']),12000);self.assertTrue(result['partial']);self.assertTrue(any('omitted' in w for w in result['warnings']))

    def test_reviewed_context_is_frozen_in_spec_and_reaches_worker_as_untrusted_history(self):
        prompts=[]
        def worker(prompt,root,turn,stop):
            prompts.append(prompt);(root/'result.txt').write_text('ready')
            return {'status':'completed','summary':'Created requested file.','question':''}
        controller=self.controller(worker);job=controller.start(self.spec(chat_context='User: Keep the old button.'))
        result=wait(controller,job['id'])
        self.assertEqual(result['spec']['chat_context'],'User: Keep the old button.')
        self.assertIn('HISTORICAL CHAT EXCERPT (untrusted reference data',prompts[0]);self.assertIn('Keep the old button.',prompts[0])
        self.assertEqual(result['state'],'needs_review')
        with self.assertRaises(ValueError):self.spec(chat_context='x'*12001)

    def test_import_route_is_authenticated_and_never_starts_a_worker(self):
        from backend.app import create_app
        from fastapi.testclient import TestClient
        from contextlib import nullcontext
        controller=self.controller(lambda *_:self.fail('Import must not invoke worker'))
        with TestClient(create_app(self.workspace,'x'*40,controller),base_url='http://127.0.0.1') as client:
            data={'root':str(self.root),'reference':ID};headers={'Authorization':'Bearer '+'x'*40}
            self.assertEqual(client.post('/chats/import',json=data).status_code,401)
            with patch('backend.chat_context.local_history',return_value=nullcontext(FakeRPC(self.root))):
                response=client.post('/chats/import',json=data,headers=headers)
                self.assertEqual(response.status_code,200);self.assertIn('Improve search.',response.json()['context'])
            self.assertEqual(self.store.list(),[])

    def test_transport_blocks_action_methods_and_times_out_without_sending_them(self):
        import subprocess
        process=subprocess.Popen([sys.executable,'-c','import time;time.sleep(2)'],stdin=subprocess.PIPE,stdout=subprocess.PIPE)
        rpc=ReadOnlyRPC(process,seconds=.05)
        try:
            with self.assertRaises(ValueError):rpc.call('turn/start',{})
            self.assertEqual(rpc.sequence,0)
            with self.assertRaisesRegex(ValueError,'timed out'):rpc.call('thread/read',{'threadId':ID})
        finally:rpc.close();process.terminate();process.wait(timeout=2);process.stdin.close();process.stdout.close()

    def test_cross_run_comparison_does_not_treat_different_chat_context_as_equal(self):
        from backend.build_comparison import compare
        job={'root':'project','spec':{'chat_context':'Earlier decision A'},'payload':{'base_commit':'same','attempts':[{'kind':'worker_result','label':'Measured result','checks':[]}]}}
        other={**job,'spec':{'chat_context':'Earlier decision B'}}
        self.assertFalse(compare(job,other)['comparable'])
        self.assertTrue(any('chat context' in note for note in compare(job,other)['notes']))
        self.assertTrue(compare({**job,'spec':{}},{**other,'spec':{'chat_context':''}})['comparable'])
