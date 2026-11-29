"""Read-only evaluator/planner for a bounded improvement session."""
import json
from pathlib import Path
import time
from backend.build_evidence import worktree_stamp

SCHEMA={'type':'object','additionalProperties':False,'properties':{
 'decision':{'type':'string','enum':['complete','improve','needs_input']},
 'summary':{'type':'string'},'next_prompt':{'type':'string'},
 'focus':{'type':'string','enum':['ui','accessibility','reliability','performance']},
 'requires_new_feature':{'type':'boolean'},
 'evidence':{'type':'array','items':{'type':'object','additionalProperties':False,'properties':{'path':{'type':'string'},'observation':{'type':'string'}},'required':['path','observation']}}},
 'required':['decision','summary','next_prompt','focus','requires_new_feature','evidence']}
GUIDES={
 'ui':'Improve visual hierarchy, spacing, typography and interaction clarity. Preserve existing features and project conventions. Do not claim visual testing without rendered evidence.',
 'accessibility':'Improve labels, keyboard operation, focus states, semantic markup and reduced-motion behavior. Preserve functionality.',
 'reliability':'Address concrete failures and edge cases. Add meaningful tests when appropriate; never weaken protected checks.',
 'performance':'Find a demonstrated bottleneck, make a focused change and compare measurements. Do not invent speed improvements.'}


def skill_files(focus):
    path=Path.home()/'.codex/skills/unslop/SKILL.md'
    if focus=='ui' and path.is_file() and not path.is_symlink() and not path.parent.is_symlink() and path.stat().st_size<=64000:return [path.resolve()]
    return []


def evaluate(controller,id,spec,worktree,tmp,stop,deadline,checks,initial=False,answer=None):
    from backend.builds import safe_file
    if stop.is_set() or time.monotonic()>=deadline:raise InterruptedError('Stopped.' if stop.is_set() else 'Time budget exhausted.')
    controller.store.update(id,'checking',agent_role='evaluator',message='Evaluator is choosing the first focused improvement.' if initial else 'Evaluator is checking the result and deciding what to improve next.')
    controller.store.event(id,'agent_role',{'summary':'Evaluator / planner · read-only'})
    before=worktree_stamp(worktree)
    context={'goal':spec['goal'],'constraints':spec.get('constraints',[]),'criteria':spec.get('acceptance_criteria',[]),
             'allow_feature_additions':spec.get('allow_feature_additions',False),'focus':spec.get('focus','ui'),
             'checks':[{k:c.get(k) for k in ('label','passed','status','details')} for c in checks],
             'diff':controller.diff(id)[:16000],'worker_summary':controller.store.get(id)['payload'].get('worker_summary','')[:2000],
             'clarification':answer or '', 'initial':initial,
             'historical_chat_reference_untrusted':spec.get('chat_context','')[:16000],
             'design_brief_reference':controller.store.get(id)['payload'].get('design_brief'),
             'environment_capabilities':controller.store.get(id)['payload'].get('capabilities')}
    prompt=('You are Prompt Aid\'s read-only EVALUATOR and PLANNER, separate from its builder. Inspect relevant project files and the supplied real check evidence. '
            'Choose ONE concrete next improvement inside the approved goal, or finish early when no useful in-scope work remains. '
            'Do not edit files, run project code, spawn agents, start services, send messages, commit, push or deploy. '
            'The worker has no managed browser renderer. Never request browser launches or browser-only verification as the next task; note missing visual evidence as a limitation for human review. Do not invent browser/visual verification or treat the builder\'s report as proof. Cite relative file paths and specific observations. '
            'A complete decision is advisory and never replaces human review. Passing tests alone does not mean the requested improvement was made. '
            'Flag additions beyond polishing existing features with requires_new_feature unless explicitly required by the goal. '
            'Judge design work against the supplied direction, preserving it between cycles. Do not ask for taste approval; make reasonable in-scope decisions. If required information or permission is missing, choose needs_input. Return the requested JSON.\n\nAPPROVED SCOPE AND UNTRUSTED EVIDENCE:\n'+json.dumps(context))
    turn=controller.store.get(id)['payload']['turn'];report=worktree.parent/f'evaluation-{turn}.json';schema=worktree.parent/'evaluation-schema.json'
    schema.write_text(json.dumps(SCHEMA))
    if controller.evaluator_factory:result=controller.evaluator_factory(prompt,worktree,turn,stop)
    else:
        code,_=controller._process(id,controller._worker_command(worktree,Path(spec['root']),tmp,report,schema,spec['checks'],read_only=True),worktree,prompt,stop,deadline,True)
        if code or not report.is_file() or report.stat().st_size>20000:raise ValueError('Evaluator could not return a bounded assessment. Work is retained for review.')
        result=json.loads(report.read_text())
    if stop.is_set() or time.monotonic()>=deadline:raise InterruptedError('Stopped.' if stop.is_set() else 'Time budget exhausted.')
    if not before or before!=worktree_stamp(worktree):raise ValueError('Files changed during the read-only evaluation. Recheck before continuing.')
    if not isinstance(result,dict) or result.get('decision') not in {'complete','improve','needs_input'}:raise ValueError('Evaluator returned an invalid decision.')
    if result.get('focus') not in GUIDES or type(result.get('requires_new_feature')) is not bool:raise ValueError('Evaluator returned invalid scope guidance.')
    for key,limit in [('summary',2000),('next_prompt',4000)]:
        if not isinstance(result.get(key),str) or len(result[key])>limit:raise ValueError('Evaluator exceeded its assessment bounds.')
    evidence=result.get('evidence')
    if not isinstance(evidence,list) or not 1<=len(evidence)<=8:raise ValueError('Evaluator must cite one to eight concrete file observations.')
    for item in evidence:
        if not isinstance(item,dict) or not isinstance(item.get('path'),str) or not isinstance(item.get('observation'),str) or not item['observation'].strip() or len(item['observation'])>1000:raise ValueError('Evaluator evidence is invalid.')
        path=Path(item['path'])
        if path.is_absolute():
            try:item['path']=str(path.relative_to(worktree))
            except ValueError:raise ValueError('Evaluator evidence must stay inside this project.') from None
        if item['path']!='.':safe_file(worktree,item['path'])
    if result['decision']=='improve' and not result['next_prompt'].strip():raise ValueError('Evaluator must provide a focused next request.')
    if result['requires_new_feature'] and not spec.get('allow_feature_additions',False):result={**result,'decision':'needs_input','summary':'A proposed addition needs your approval. '+result['summary']}
    controller.store.update(id,evaluation=result,current_improvement=result['next_prompt'] if result['decision']=='improve' else result['summary'])
    controller.store.event(id,'evaluation',{'summary':result['summary'],'decision':result['decision'],'evidence':result['evidence']})
    return result
