import json
from pathlib import Path
from unittest.mock import patch
from backend.browser_capabilities import capabilities
from test_builds import BuildFixture,wait
from test_improvement_sessions import assessment
from backend.builds import BuildController

class BrowserCapabilitiesTests(BuildFixture):
    def test_browser_capability_is_unavailable_without_a_managed_renderer(self):
        browser=capabilities()['browser_testing']
        self.assertFalse(browser['available']);self.assertIn('Do not launch host Chrome',browser['instructions'])
        self.assertIn('unverified',browser['instructions'])
    def test_skill_guidance_cannot_implicitly_promise_a_browser_renderer(self):
        prompts=[]
        def worker(prompt,root,turn,stop):
            prompts.append(prompt);(root/'result.txt').write_text('ready')
            return {'status':'completed','summary':'Source check passed; visual behavior unverified.','question':''}
        def evaluator(prompt,root,turn,stop):
            self.assertIn('environment_capabilities',prompt)
            self.assertIn('Never request browser launches',prompt)
            return assessment('complete' if turn else 'improve')
        c=BuildController(self.store,worker_factory=worker,evaluator_factory=evaluator);self.controllers.append(c)
        job=c.start(self.spec(timed_improvement=True,focus='reliability'))
        result=wait(c,job['id']);self.assertEqual(result['state'],'needs_review')
        self.assertIn('ENVIRONMENT CAPABILITIES',prompts[0]);self.assertIn('Do not launch host Chrome',prompts[0])
        self.assertFalse(result['payload']['capabilities']['browser_testing']['available'])
