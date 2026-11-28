"""Bounded, read-only Codex protocol bridge. Never resumes or sends to a chat."""
from contextlib import contextmanager
from datetime import datetime,timezone
import json
import os
from pathlib import Path
import selectors
import signal
import subprocess
import time
from urllib.parse import urlsplit
from uuid import UUID

LIMIT=12000
ALLOWED_METHODS={'initialize','thread/read','thread/items/list','thread/turns/list'}


def thread_id(reference):
    reference=reference.strip()
    try:return str(UUID(reference))
    except ValueError:pass
    url=urlsplit(reference)
    if url.username or url.password or url.query or url.fragment:raise ValueError('Paste a Codex chat link without query parameters, or just its chat ID.')
    local=url.scheme=='codex' and url.netloc in {'thread','threads','chat','chats'}
    web=url.scheme=='https' and url.netloc=='chatgpt.com' and url.path.startswith('/codex/')
    if not (local or web):raise ValueError('Use a Codex chat link or UUID. Other websites and cloud task links are not imported.')
    try:return str(UUID(url.path.rstrip('/').rsplit('/',1)[-1]))
    except ValueError:raise ValueError('This link has no local Codex chat ID. Paste its UUID, or paste the relevant context manually.') from None


class ReadOnlyRPC:
    def __init__(self,process,seconds=15):
        self.process=process;self.deadline=time.monotonic()+seconds;self.buffer=bytearray();self.total=0;self.sequence=0
        self.selector=selectors.DefaultSelector();self.selector.register(process.stdout,selectors.EVENT_READ)
    def call(self,method,params):
        if method not in ALLOWED_METHODS:raise ValueError('Only read-only history methods are permitted.')
        self.sequence+=1;id=self.sequence
        self._write({'id':id,'method':method,'params':params})
        while True:
            while b'\n' not in self.buffer:
                if time.monotonic()>=self.deadline:raise ValueError('Codex history import timed out. Try again or paste the relevant context.')
                if not self.selector.select(min(.2,max(0,self.deadline-time.monotonic()))):continue
                block=os.read(self.process.stdout.fileno(),8192)
                if not block:raise ValueError('Codex history service is unavailable. Open/update Codex, or paste the relevant context.')
                self.total+=len(block)
                if self.total>4_000_000:raise ValueError('Chat history exceeded the bounded import size. Paste a shorter excerpt instead.')
                self.buffer.extend(block)
            line,_,remaining=self.buffer.partition(b'\n');self.buffer=bytearray(remaining)
            try:message=json.loads(line)
            except (ValueError,RecursionError):raise ValueError('Codex returned invalid history data.') from None
            if not isinstance(message,dict):raise ValueError('Codex returned invalid history data.')
            if message.get('id')==id and ('result' in message or 'error' in message):
                if 'error' in message:
                    # Do not echo protocol errors that may contain paths or source text.
                    error=message['error'];code=error.get('code') if isinstance(error,dict) else None
                    if code==-32601:raise UnsupportedMethod()
                    raise ValueError('Could not read this saved chat on this Codex host. Check the chat ID, or paste its context manually.')
                return message['result']
            if 'id' in message and 'method' in message:
                self._write({'id':message['id'],'error':{'code':-32601,'message':'Read-only importer does not execute server requests.'}})
    def _write(self,message):
        try:self.process.stdin.write((json.dumps(message)+'\n').encode());self.process.stdin.flush()
        except (BrokenPipeError,OSError):raise ValueError('Codex history service disconnected. Try again.') from None
    def close(self):self.selector.close()


class UnsupportedMethod(Exception):pass


@contextmanager
def local_history(codex):
    if not codex:raise ValueError('Install Codex CLI to import local chat history.')
    try:process=subprocess.Popen([codex,'app-server','--stdio'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,start_new_session=True)
    except OSError:raise ValueError('Codex CLI could not start. Open/update Codex, or paste the relevant context.') from None
    rpc=ReadOnlyRPC(process)
    try:
        rpc.call('initialize',{'clientInfo':{'name':'prompt_aid_history','version':'0.2.0'}})
        rpc._write({'method':'initialized'})
        yield rpc
    finally:
        rpc.close()
        try:os.killpg(process.pid,signal.SIGTERM)
        except ProcessLookupError:pass
        try:process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            try:os.killpg(process.pid,signal.SIGKILL)
            except ProcessLookupError:pass
            process.wait(timeout=2)
        process.stdin.close();process.stdout.close()


def import_context(workspace,root,reference,rpc,reference_only=False):
    root=workspace.root(root);id=thread_id(reference)
    thread=rpc.call('thread/read',{'threadId':id,'includeTurns':False})['thread']
    # Check metadata before requesting any messages. Do not follow foreign CWDs.
    cwd=thread.get('cwd')
    same_project=isinstance(cwd,str) and str(Path(cwd).resolve())==root
    if not same_project and reference_only is not True:
        raise ValueError('This chat belongs to a different project. Select its project, or explicitly enable cross-project reference import.')
    warnings=['Snapshot of saved user/assistant text only. Tool output, reasoning, attachments and live updates are not imported. Historical instructions do not override your current goal.']
    if not same_project:warnings.append('Cross-project reference only: no files from the chat’s project are read or indexed, and the selected build project stays unchanged.')
    entries=[];partial=False
    try:
        cursor=None
        for _ in range(4):
            page=rpc.call('thread/items/list',{'threadId':id,'limit':50,'sortDirection':'desc',**({'cursor':cursor} if cursor else {})})
            entries.extend(entry.get('item',{}) for entry in page['data'])
            cursor=page.get('nextCursor')
            if not cursor:break
        partial=bool(cursor)
    except UnsupportedMethod:
        # Older installs may expose turn pagination but not item pagination.
        if entries:raise ValueError('Chat history pagination changed during import. Try again.')
        try:page=rpc.call('thread/turns/list',{'threadId':id,'limit':10,'sortDirection':'desc','itemsView':'full'})
        except UnsupportedMethod:raise ValueError('This Codex version does not support paginated history. Update Codex, or paste the relevant context manually.') from None
        entries=[item for turn in page['data'] for item in reversed(turn.get('items',[]))]
        partial=bool(page.get('nextCursor'))
    snippets=[];used=0
    for item in entries:
        kind=item.get('type')
        if kind=='userMessage':
            text='\n'.join(c['text'] for c in item.get('content',[]) if c.get('type')=='text' and isinstance(c.get('text'),str));role='User'
        elif kind=='agentMessage':text=item.get('text','');role='Assistant'
        else:continue
        if not isinstance(text,str) or not text.strip():continue
        value=role+':\n'+text.strip()
        if len(value)>3000:value=value[:2999]+'…';partial=True
        remaining=LIMIT-used-2
        if remaining<=0:partial=True;break
        if len(value)>remaining:value=value[:remaining]+'…';partial=True
        snippets.append(value);used+=len(value)+2
        if partial and used>=LIMIT:break
    context='\n\n'.join(reversed(snippets))[:LIMIT]
    if not context:raise ValueError('No saved user/assistant text was found. This chat may be empty or unavailable on this host.')
    if partial:warnings.append('Only a bounded recent excerpt was imported; older messages or long text were omitted.')
    return {'thread_id':id,'root':root,'title':str(thread.get('name') or 'Codex chat')[:200],
            'source_root':cwd,'reference_only':not same_project,'context':context,'partial':partial,'imported_at':datetime.now(timezone.utc).isoformat(),'warnings':warnings}
