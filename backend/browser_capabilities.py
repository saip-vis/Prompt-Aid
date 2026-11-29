"""Explicit worker capabilities; instruction guidance is not an OS security boundary."""


def capabilities():
    return {'browser_testing':{'available':False,
        'reason':'No managed browser renderer is configured for the isolated coding worker.',
        'instructions':'Do not launch host Chrome, Chromium, Safari, WebKit, Firefox or Playwright browsers, or retry headless flags. Do not disable browser sandboxes or automate host apps. Use source checks and approved tests; report browser/visual behavior as unverified. A human can preview the retained work separately.'}}
