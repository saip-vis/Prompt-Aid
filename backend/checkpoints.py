"""Local Git snapshots using a private index; never moves HEAD or stages user files."""
import os
from pathlib import Path
import subprocess
import tempfile
import signal
import time


def run(root,*args,index=None,check=True,input=None,stop=None,deadline=None):
    env={k:v for k,v in os.environ.items() if not k.startswith('GIT_')}
    if index:env['GIT_INDEX_FILE']=str(index)
    env.update(GIT_AUTHOR_NAME='Prompt Aid',GIT_AUTHOR_EMAIL='local@promptaid.invalid',GIT_COMMITTER_NAME='Prompt Aid',GIT_COMMITTER_EMAIL='local@promptaid.invalid')
    if (stop and stop.is_set()) or (deadline and time.monotonic()>=deadline):raise InterruptedError('Stopped.' if stop and stop.is_set() else 'Time budget exhausted.')
    command=['git','-c','core.hooksPath=/dev/null','-c','core.fsmonitor=false','-c','commit.gpgsign=false','-C',str(root),*args]
    process=subprocess.Popen(command,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True)
    expires=min(time.monotonic()+30,deadline or float('inf'))
    try:
        while True:
            if (stop and stop.is_set()) or time.monotonic()>=expires:
                raise InterruptedError('Stopped.' if stop and stop.is_set() else 'Checkpoint time budget exhausted.')
            try:
                stdout,stderr=process.communicate(input=input,timeout=.1)
                result=subprocess.CompletedProcess(command,process.returncode,stdout,stderr);break
            except subprocess.TimeoutExpired:input=None
    finally:
        if process.poll() is None:
            os.killpg(process.pid,signal.SIGTERM)
            try:process.wait(timeout=2)
            except subprocess.TimeoutExpired:os.killpg(process.pid,signal.SIGKILL);process.wait()
        for stream in (process.stdin,process.stdout,process.stderr):
            if stream:stream.close()
    if check and result.returncode:raise ValueError('Could not save the local checkpoint. Your files and staging were not changed. '+result.stderr.decode(errors='replace')[-500:])
    return result


def nested_projects(root):
    found=[]
    with os.scandir(root) as entries:
        for i,entry in enumerate(entries):
            if i>=256:break
            if entry.name.startswith('.') or not entry.is_dir(follow_symlinks=False):continue
            if (Path(entry.path)/'.git').exists():found.append(entry.name)
    return sorted(found)


def readiness(root,stop=None,deadline=None):
    def git(*args,**kwargs):return run(root,*args,stop=stop,deadline=deadline,**kwargs)
    root=str(Path(root).resolve());repo=git('rev-parse','--show-toplevel',check=False)
    valid=repo.returncode==0 and repo.stdout.decode().strip()==root
    if not valid:return {'ready':False,'checkpoint_available':False,'readiness_message':'Choose the Git project root, or start a new project from the Project menu.'}
    nested=nested_projects(root)
    if nested:return {'ready':False,'checkpoint_available':False,'readiness_message':'This folder contains separate Git projects ('+', '.join(nested[:4])+'). Choose the specific project using Project → Choose project folder…'}
    conflicts=bool(git('ls-files','-u','-z').stdout)
    if conflicts:return {'ready':False,'checkpoint_available':False,'readiness_message':'Resolve this project’s Git conflicts before starting. Your files have not been changed.'}
    head=git('rev-parse','--verify','HEAD',check=False)
    ready=head.returncode==0 and not git('status','--porcelain').stdout.strip()
    return {'ready':ready,'checkpoint_available':not ready,'readiness_message':
        'Your project is ready. Changes will be made in a separate worktree.' if ready else
        'Ready to save a local checkpoint and start. Your branch, staged changes and working files will stay as they are. Ignored files are excluded.'}


def create(root,directory,id,stop=None,deadline=None):
    def git(*args,**kwargs):return run(root,*args,stop=stop,deadline=deadline,**kwargs)
    state=readiness(root,stop,deadline)
    if not state['checkpoint_available']:
        head=git('rev-parse','--verify','HEAD',check=False)
        if readiness(root,stop,deadline)['ready']:return head.stdout.decode().strip(),None
        raise ValueError(state['readiness_message'])
    # A submodule is a separate project; a parent snapshot cannot capture its dirty files.
    entries=git('ls-files','--stage','-z').stdout.split(b'\0')
    for entry in entries:
        if entry.startswith(b'160000 '):
            path=entry.split(b'\t',1)[1].decode(errors='surrogateescape');subroot=Path(root)/path
            subhead=run(subroot,'rev-parse','HEAD',check=False,stop=stop,deadline=deadline)
            expected=entry.split(b' ')[1]
            if subhead.returncode or subhead.stdout.strip()!=expected or run(subroot,'status','--porcelain',stop=stop,deadline=deadline).stdout:
                raise ValueError('Save changes inside submodule '+path+' separately before creating this checkpoint.')
    directory=Path(directory);directory.mkdir(parents=True,exist_ok=True,mode=0o700)
    with tempfile.TemporaryDirectory(prefix='checkpoint-',dir=directory) as temp:
        index=Path(temp)/'index'
        parent=git('rev-parse','--verify','HEAD',check=False)
        git('read-tree',parent.stdout.decode().strip() if parent.returncode==0 else '--empty',index=index)
        git('add','-A','--','.',index=index)
        embedded=[entry.split(b'\t',1)[1].decode(errors='replace') for entry in git('ls-files','--stage','-z',index=index).stdout.split(b'\0') if entry.startswith(b'160000 ')]
        if embedded:raise ValueError('This folder contains a separate Git project: '+embedded[0]+'. Choose that project folder instead of its parent.')
        # Detect edits while Git captured files, rather than silently starting from mixed work.
        if git('diff','--quiet','--',index=index,check=False).returncode or git('ls-files','--others','--exclude-standard','-z',index=index).stdout:
            raise ValueError('Project files changed while saving the checkpoint. Try Create checkpoint & start again.')
        tree=git('write-tree',index=index).stdout.decode().strip()
        args=['commit-tree',tree]
        if parent.returncode==0:args+=['-p',parent.stdout.decode().strip()]
        commit=git(*args,input=b'Prompt Aid local starting checkpoint\n').stdout.decode().strip()
        ref='refs/prompt-aid/checkpoints/'+id
        git('update-ref',ref,commit,'0'*len(commit))
        return commit,ref
