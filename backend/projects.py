"""Explicit project creation/registration. No implicit ancestor/root expansion."""
from pathlib import Path
import subprocess


def git(root,*args):
    return subprocess.run(['git','-c','core.hooksPath=/dev/null','-c','core.fsmonitor=false','-c','commit.gpgsign=false','-c','core.attributesFile=/dev/null','-C',str(root),*args],capture_output=True,text=True,timeout=15)


def validate_root(root):
    candidate=Path(root).expanduser()
    if not candidate.is_absolute() or candidate.is_symlink():raise ValueError('Choose an absolute, existing project folder, not a symlink.')
    candidate=candidate.resolve(strict=True)
    if not candidate.is_dir() or candidate==Path(candidate.anchor):raise ValueError('Choose a project folder.')
    result=git(candidate,'rev-parse','--show-toplevel')
    if result.returncode or result.stdout.strip()!=str(candidate):raise ValueError('Choose the Git project root itself. A chat folder may contain several projects; choose the one you want to improve.')
    return str(candidate)


def register(store,root,approved):
    if approved is not True:raise ValueError('Approve adding this exact project folder.')
    root=validate_root(root)
    with store.connect() as db:
        if not db.execute('SELECT root FROM explicit_roots WHERE root=?',(root,)).fetchone() and db.execute('SELECT count(*) FROM explicit_roots').fetchone()[0]>=50:raise ValueError('The project list is full (50 added folders). Use an existing project or a separate workspace configuration.')
        db.execute('INSERT OR IGNORE INTO explicit_roots VALUES(?)',(root,))
    with store.lock:store.roots.add(root)
    return {'root':root,'roots':sorted(store.roots)}


def create(store,root,approved):
    if approved is not True:raise ValueError('Approve creating this project.')
    path=Path(root).expanduser()
    if not path.is_absolute() or path.exists() or path.is_symlink() or not path.parent.is_dir():raise ValueError('Choose a new folder inside an existing directory. Existing folders are never overwritten.')
    path=path.parent.resolve(strict=True)/path.name
    if not path.name or path.name in {'.','..'}:raise ValueError('Choose a new project name.')
    path.mkdir(mode=0o700)
    (path/'README.md').write_text('# '+path.name+'\n\nCreated for a Prompt Aid improvement session. Describe your goal in the app.\n')
    (path/'.gitignore').write_text('.env\n.env.*\nnode_modules/\n.venv/\n__pycache__/\n*.py[cod]\n.pytest_cache/\ncoverage/\n.DS_Store\n')
    for args in [('init','-q','--template='),('add','README.md','.gitignore'),('-c','user.name=Prompt Aid','-c','user.email=local@promptaid.invalid','commit','-qm','Initial project checkpoint')]:
        result=git(path,*args)
        if result.returncode:raise ValueError('Project files were created, but Git setup could not finish. Inspect '+str(path)+' before trying again.')
    return register(store,str(path),True)


def chat_preview(codex,reference):
    from backend.chat_context import local_history,thread_id
    id=thread_id(reference)
    with local_history(codex) as rpc:thread=rpc.call('thread/read',{'threadId':id,'includeTurns':False})['thread']
    if thread.get('id')!=id or not isinstance(thread.get('cwd'),str):raise ValueError('The chat workspace could not be identified.')
    folder=thread['cwd'];ready=False;notice=''
    try:folder=validate_root(folder);ready=True
    except (ValueError,OSError) as exc:notice=str(exc)
    return {'thread_id':id,'title':str(thread.get('name') or 'Codex chat')[:200],'root':folder,'ready':ready,'notice':notice}
