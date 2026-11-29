"""Explicit, project-isolated starting versions for cumulative improvement sessions."""
from pathlib import Path
import subprocess
from backend.build_evidence import worktree_stamp

RESULT_STATES={'needs_review','verified','budget_exhausted','stopped','needs_input','failed','blocked_setup','checks_passed'}


def resolve(store,root,id,stamp=None):
    from backend.builds import git
    root=store.workspace.root(root);job=store.get(id)
    if job['root']!=root:raise ValueError('The starting result belongs to a different project.')
    if job['state'] not in RESULT_STATES or job['payload'].get('turn',0)<1:raise ValueError('Choose a saved result that is no longer running.')
    path=Path(job['payload'].get('worktree') or '')
    expected=store.directory/id/'worktree'
    if path.is_symlink() or path.resolve()!=expected.resolve() or not path.is_dir():raise ValueError('The saved result folder is unavailable. Choose project files explicitly to start fresh.')
    common=lambda folder:git(folder,'rev-parse','--path-format=absolute','--git-common-dir').stdout.strip()
    if common(path)!=common(root):raise ValueError('The saved result is not a worktree of this project.')
    current=worktree_stamp(path)
    if not current:raise ValueError('The saved result cannot be snapshotted safely. Inspect it before continuing.')
    if stamp is not None and stamp!=current:raise ValueError('The starting result changed after selection. Refresh the starting version and review again.')
    return job,path,current


def summary(job,stamp):
    return {'id':job['id'],'created_at':job['created_at'],'goal':job['spec']['goal'][:300],
            'stamp':stamp,'state':job['state'],'path':job['payload']['worktree']}


def latest(store,root):
    root=store.workspace.root(root)
    with store.connect() as db:
        rows=db.execute('SELECT id,payload FROM builds WHERE root=? AND state IN ('+','.join('?' for _ in RESULT_STATES)+") AND json_extract(payload,'$.turn')>=1 ORDER BY created_at DESC LIMIT 1", (root,*sorted(RESULT_STATES))).fetchall()
    import json
    for row in rows:
        if json.loads(row['payload']).get('turn',0)<1:continue
        try:
            job,_,stamp=resolve(store,root,row['id'])
            return {'latest':summary(job,stamp),'unavailable':False,'notice':''}
        except (ValueError,OSError,RuntimeError,subprocess.SubprocessError) as exc:
            # Never silently reset to an older version or original project files.
            return {'latest':None,'unavailable':True,'notice':str(exc)}
    return {'latest':None,'unavailable':False,'notice':'No saved result yet. The first session starts from your project files.'}


def snapshot(controller,id,spec,directory,stop,deadline):
    from backend.checkpoints import create
    parent,path,stamp=resolve(controller.store,spec['root'],spec['base_build_id'],spec['base_stamp'])
    base,ref=create(path,directory,id,stop,deadline)
    if worktree_stamp(path)!=stamp:raise ValueError('The starting result changed while it was being saved. Refresh and retry.')
    controller.store.update(id,parent_build_id=parent['id'],starting_version=summary(parent,stamp),checkpoint_commit=base,checkpoint_ref=ref)
    controller.store.event(id,'starting_version',{'summary':'Continuing saved result '+parent['id'][:8]+'; original project and previous result stay untouched.','parent_build_id':parent['id'],'commit':base})
    return base
