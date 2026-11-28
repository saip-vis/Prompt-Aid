"""Deterministic controls for the protected offer validator; never a model confidence score."""
import copy
import re
from backend.creator_checks import RULES, validate


def control_output(pack):
    result=[]
    for case in pack['cases']:
        item={'id':case['id'],**copy.deepcopy(case['expected'])};body=case['body'];evidence={}
        for field in ('budget','currency','deadline'):
            value=item[field]
            if value is None:evidence[field]=None
            else:
                # Preserve literal source text, including commas in money amounts.
                if field=='budget':
                    matches=[m for m in re.finditer(r'\d+(?:,\d{3})*(?:\.\d+)?',body) if float(m[0].replace(',',''))==value]
                else:matches=list(re.finditer(re.escape(str(value)),body))
                if not matches:raise ValueError('Expected '+field+' must appear literally in the source message.')
                evidence[field]=matches[0][0]
        if any(not value or value not in body for value in item['deliverables']):raise ValueError('Every deliverable must appear literally in the source message.')
        evidence['deliverables']=list(item['deliverables']);item['evidence']=evidence;result.append(item)
    return result


def audit(pack,rules,validator=validate):
    rules=list(dict.fromkeys(rule for rule in rules if rule in RULES))
    if not rules:return {'status':'unsupported','summary':'Strength audit currently supports protected offer checks only.','faults_caught':0,'faults_total':0,'controls_accepted':0,'controls_total':0,'tests':[]}
    base=control_output(pack)
    def accepts(output):return all(all(v['passed'] for v in validator(pack,output,rule)) for rule in rules)
    controls=[{'name':'Source-backed valid output','passed':accepts(base)}]
    mutations=[]
    for field in ('budget','currency','deadline'):
        if field not in rules:continue
        for missing in (False,True):
            index=next((i for i,item in enumerate(base) if (item[field] is None)==missing),None)
            if index is None:continue
            output=copy.deepcopy(base)
            output[index][field]=123456789 if field=='budget' else 'ZZZ' if field=='currency' else '2099-01-01'
            mutations.append((('Invented missing ' if missing else 'Changed stated ')+field,output))
    if 'source_evidence' in rules:
        output=copy.deepcopy(base);output[0]['evidence']={};mutations.append(('Removed source evidence',output))
        output=copy.deepcopy(base);output[0]['deliverables'].append('unsupported deliverable');mutations.append(('Invented deliverable',output))
        output=copy.deepcopy(base);output[0]['needs_review']=not output[0]['needs_review'];mutations.append(('Flipped review flag',output))
    output=copy.deepcopy(base);output[0]['id']='unknown-message';mutations.append(('Replaced message identity',output))
    tests=[{'name':name,'passed':not accepts(output)} for name,output in mutations]
    caught=sum(t['passed'] for t in tests);accepted=sum(c['passed'] for c in controls)
    return {'status':'passed' if caught==len(tests) and accepted==len(controls) else 'needs_attention',
            'summary':'Controlled wrong outputs should fail; valid controls should pass. This audits the validator, not the extractor or general correctness.',
            'faults_caught':caught,'faults_total':len(tests),'controls_accepted':accepted,'controls_total':len(controls),'tests':controls+tests,
            'rules':rules,'limitations':'Finite synthetic mutations for the selected offer rules. Does not audit arbitrary command checks, UI behavior, or unseen failure modes.'}
