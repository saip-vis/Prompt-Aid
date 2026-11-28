"""Explicit, private project regression cases, reused only in new frozen packs."""
import json
import math
from datetime import date
from uuid import uuid4
from backend.check_audit import control_output
from backend.creator_checks import PACK,RULES,validate


def initialize(store):
    with store.connect() as db:
        db.execute('CREATE TABLE IF NOT EXISTS regression_cases(id TEXT PRIMARY KEY,root TEXT,created_at TEXT,build_id TEXT,body TEXT,expected TEXT,reason TEXT,synthetic INTEGER,active INTEGER)')
        db.execute('CREATE INDEX IF NOT EXISTS regression_project ON regression_cases(root,active)')


def list_cases(store,root):
    root=store.workspace.root(root)
    with store.connect() as db:rows=db.execute('SELECT * FROM regression_cases WHERE root=? AND active=1 ORDER BY created_at,id',(root,)).fetchall()
    return [{**dict(row),'expected':json.loads(row['expected']),'synthetic':bool(row['synthetic'])} for row in rows]


def save(store,id,body,expected,reason,synthetic,approved):
    from backend.builds import now
    if approved is not True:raise ValueError('Approve this expectation before remembering it.')
    root=store.get(id)['root'];body=body.strip();reason=reason.strip()
    if not body or len(body)>1500 or not reason or len(reason)>1000:raise ValueError('Provide a source message (up to 1500 characters) and a reason.')
    budget=expected['budget']
    if budget is not None and (type(budget) not in (int,float) or not math.isfinite(budget) or budget<0):raise ValueError('Budget must be a finite nonnegative number or unknown.')
    if expected['deadline'] is not None:date.fromisoformat(expected['deadline'])
    case={'id':'memory-'+str(uuid4()),'body':body,'expected':expected,'synthetic':synthetic}
    pack={'cases':[case]};output=control_output(pack)
    if not all(all(item['passed'] for item in validate(pack,output,rule)) for rule in RULES):raise ValueError('Expected facts must be supported by literal source text.')
    # Lock lookup and insert together: repeated clicks cannot create duplicates.
    with store.lock:
        active=list_cases(store,root)
        for old in [*json.loads(PACK.read_text())['cases'],*active]:
            if old['body'].strip()==body and old['expected']!=expected:raise ValueError('This source already has a different expectation. Retire the saved correction first; bundled expectations cannot be overridden.')
        for old in active:
            if old['body']==body and old['expected']==expected:return old
        if len(active)>=4:raise ValueError('This project already has four active corrections. Retire one before adding another.')
        with store.connect() as db:db.execute('INSERT INTO regression_cases VALUES(?,?,?,?,?,?,?,?,1)',(case['id'],root,now(),id,body,json.dumps(expected),reason,int(synthetic)))
        return next(value for value in list_cases(store,root) if value['id']==case['id'])


def retire(store,root,id,approved):
    root=store.workspace.root(root)
    if approved is not True:raise ValueError('Approve retiring this correction.')
    with store.connect() as db:
        if not db.execute('UPDATE regression_cases SET active=0 WHERE id=? AND root=? AND active=1',(id,root)).rowcount:raise KeyError('Active correction not found in this project.')
    return {'retired':True}
