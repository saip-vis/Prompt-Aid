import json
import random
from contextlib import closing
import sqlite3
import tempfile
import threading
import unittest
from pathlib import Path
from types import SimpleNamespace

from pydantic import ValidationError
from backend.council import Council, Request, lineup, tally, validate


class CouncilTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.req = Request(goal='Create a website for a pizza shop',count=3)
        self.seen = []

    def ask(self, stage, data, stop, deadline):
        self.seen.append((stage,data))
        if stage == 'mapping':
            return {'categories':[{'name':'Pizza shop','focus':'Identity'}, {'name':'Website','focus':'Layout'}]}
        if stage == 'proposing':
            return {'title':data['lens'].split()[0], 'idea':'Demo proposal'}
        if stage == 'discussing':
            return {'choice':data['assigned'],'strength':'Recognizable','concern':'Clutter'}
        return {'ranking':sorted(data['eligible']),'reason':'Strongest fit'}

    def create(self, ask=None):
        c = Council(self.directory,SimpleNamespace(codex=None),ask or self.ask,random.Random(42))
        self.addCleanup(c.close)
        return c

    def finish(self,c):
        key = c.start(self.req)['id']
        c.thread.join(timeout=4)
        self.assertFalse(c.thread.is_alive())
        return c.snapshot(key)

    def test_meeting_barrier_and_persistence(self):
        c = self.create()
        r = self.finish(c)
        self.assertEqual(r['stage'],'complete')
        self.assertEqual([s for s,_ in self.seen],['mapping']+['proposing']*6+['discussing']*6+['voting']*6)
        for stage,data in self.seen:
            if stage=='voting':
                self.assertEqual(len(data['meeting']),6)
                self.assertEqual(len(data['board']),6)
                self.assertEqual(len(data['eligible']),2)
        for g in r['groups']:
            self.assertEqual(g['margin'],1)
            self.assertEqual([a['votes'] for a in g['agents']],[2,1,0])
        self.assertEqual(c.snapshot(r['id'],cancel=True),r)
        other = self.create()
        self.finish(other)
        with closing(sqlite3.connect(other.db)) as db, db:
            self.assertEqual(db.execute('select sum(points) from scores').fetchone()[0],4)

    def test_margins_ties_and_weighting(self):
        for votes,margin in [('AAAAAAB',5),('AAAABBB',1),('AB',0)]:
            agents=[dict(id=chr(65+i),vote={'ranking':[v]}) for i,v in enumerate(votes)]
            self.assertEqual(tally(agents)[:2],('A' if margin else None,margin))
        rng = random.Random(19)
        teams = [lineup({'Operator':50},3,rng) for _ in range(500)]
        self.assertTrue(all(len(set(team))==3 for team in teams))
        self.assertGreater(sum('Operator' in team for team in teams),sum('Heritage' in team for team in teams))
        self.assertLess(sum('Operator' in team for team in teams),500)

    def test_invalid_choice_no_points(self):
        def ask(stage,*args):
            if stage=='voting':return dict(choice='not-an-agent',reason='invalid')
            return self.ask(stage,*args)
        c = self.create(ask)
        self.assertEqual(self.finish(c)['stage'],'failed')
        with closing(sqlite3.connect(c.db)) as db, db:
            self.assertEqual(db.execute('select count(*) from scores').fetchone()[0],0)

    def test_stop_and_concurrent_run(self):
        waiting = threading.Event()
        def ask(stage,data,stop,deadline):
            if stage=='discussing':
                waiting.set()
                stop.wait(3)
            return self.ask(stage,data,stop,deadline)
        c = self.create(ask)
        key = c.start(self.req)['id']
        self.assertTrue(waiting.wait(2))
        with self.assertRaises(ValueError):c.start(self.req)
        c.snapshot(key,cancel=True)
        c.thread.join(3)
        self.assertEqual(c.snapshot(key)['stage'],'stopped')
        with closing(sqlite3.connect(c.db)) as db, db:
            self.assertEqual(db.execute('select count(*) from scores').fetchone()[0],0)

    def test_bounds(self):
        for n in (1,8,True):
            with self.assertRaises(ValidationError):Request(goal='test',count=n)
        with self.assertRaises(ValueError):
            validate('mapping',{'categories':[dict(name='web',focus='style'),dict(name='Web ',focus='layout')]})
        with self.assertRaises(ValueError):
            validate('proposing',dict(title='x',idea='a'*751))

    def test_authenticated_routes_and_example(self):
        from fastapi.testclient import TestClient
        from backend.app import Store, create_app
        from unittest.mock import patch
        council = self.create()
        headers = {'Authorization':'Bearer '+'t'*40}
        with patch('backend.council.Council',return_value=council):
            app = create_app(Store(self.directory/'store',[Path.cwd()]),'t'*40)
        with TestClient(app, base_url='http://127.0.0.1') as client:
            self.assertEqual(client.get('/council-example').status_code,401)
            example = client.get('/council-example',headers=headers).json()
            self.assertEqual([g['name'] for g in example['groups']],['Pizza shop','Website'])
            demo = client.get('/council-ranked-example',headers=headers).json()['groups'][0]
            saved = Path(__file__).resolve().parents[1]/'backend/fixtures/council-ranked.json'
            self.assertEqual(demo,json.loads(saved.read_text())['groups'][0])
            self.assertEqual(demo['winner'],'B')
            self.assertEqual(demo['margin'],1)
            self.assertEqual(demo['rounds'][-1]['counts'],{'A':2,'B':3})
            self.assertEqual(demo['rounds'][-1]['transfers'],[dict(voter='E',source='C',target='B')])
            self.assertFalse(self.seen)
            self.assertEqual(client.post('/councils',headers=headers,json={'goal':'test','count':8}).status_code,422)
            start = client.post('/councils',headers=headers,json=self.req.model_dump()).json()
            council.thread.join(3)
            url = '/councils/'+start['id']
            self.assertEqual(client.get(url,headers=headers).json()['stage'],'complete')
            self.assertEqual(client.post(url+'/stop',headers=headers).json()['stage'],'complete')
            self.assertEqual(client.get('/councils/missing',headers=headers).status_code,404)

    def test_ranked_transfer_and_tiebreak(self):
        def run(votes):
            return tally([dict(id=chr(65+i),vote={'ranking':list(v)}) for i,v in enumerate(votes)])
        winner,margin,rounds = run(['BCDE','ACDE','BADE','ABCE','CBAD'])
        self.assertEqual((winner,margin),('B',1))
        self.assertEqual(rounds[0]['eliminated'],['D','E'])
        self.assertEqual(rounds[1]['eliminated'],['C'])
        self.assertEqual(rounds[2]['transfers'],[dict(voter='E',source='C',target='B')])
        self.assertEqual(rounds[2]['counts'],{'A':2,'B':3})
        self.assertTrue(all(sum(r['counts'].values())==5 for r in rounds))
        # 2-1-1-1. D has the least second-place support.
        w,m,rs=run(['BCDE','ACDE','ABDE','CBAE','DBAC'])
        self.assertTrue(rs[1]['tiebreak'])
        self.assertEqual(rs[1]['eliminated'],['D'])
        self.assertEqual((w,m),('B',1))
        self.assertEqual(run(['BC','CA','AB'])[:2],(None,0))

    def test_invalid_rankings(self):
        for ranking in (['A','A'], ['B'], ['B','Z'], 'AB', [[], 'A'], []):
            with self.assertRaises(ValueError):
                validate('voting',dict(ranking=ranking,reason='why'),['A','B'])
