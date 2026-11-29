"""Explicit approval and bounded, project-scoped Build-mode routes."""
from typing import Annotated,Literal
from pydantic import BaseModel,ConfigDict,Field,model_validator
class Input(BaseModel):
    model_config=ConfigDict(extra="forbid",strict=True)

Text=Annotated[str,Field(min_length=1,max_length=1000)]
Argument=Annotated[str,Field(max_length=1000)]
class Check(Input):
    kind:Literal['command','file_exists','file_contains','creator_offer']
    label:str=Field(min_length=1,max_length=100)
    argv:list[Argument]=Field(default_factory=list,max_length=24)
    path:str|None=Field(default=None,min_length=1,max_length=1024)
    text:str|None=Field(default=None,min_length=1,max_length=2000)
    timeout_seconds:int=Field(default=30,ge=1,le=120)
    rule:Literal['budget','currency','deadline','source_evidence']|None=None
    criterion_indices:list[Annotated[int,Field(ge=0,le=11)]]=Field(default_factory=list,max_length=12)
    @model_validator(mode='after')
    def valid_check(self):
        if self.kind=='command':
            if not self.argv or not self.argv[0].strip() or any('\0' in a for a in self.argv) or self.path is not None or self.text is not None:raise ValueError('Command checks need argv only.')
        else:
            if not self.path or self.argv:raise ValueError('File checks need a relative path.')
            # Validate lexical traversal without reading user files.
            from pathlib import PurePath
            if PurePath(self.path).is_absolute() or '..' in PurePath(self.path).parts:raise ValueError('File check path must stay inside the worktree.')
            if self.kind=='file_contains' and self.text is None:raise ValueError('Provide the required literal text.')
            if self.kind=='file_exists' and self.text is not None:raise ValueError('File existence check does not take text.')
            if self.kind=='creator_offer' and (self.rule is None or self.text is not None or not self.path.endswith('.py')):raise ValueError('Protected creator checks need a Python extractor path and a supported rule.')
        if self.kind!='creator_offer' and self.rule is not None:raise ValueError('Rules are only supported by protected creator checks.')
        return self
class StartBuild(Input):
    root:str=Field(min_length=1,max_length=4096)
    goal:str=Field(min_length=1,max_length=12000)
    constraints:list[Text]=Field(default_factory=list,max_length=20)
    acceptance_criteria:list[Text]=Field(default_factory=list,max_length=12)
    checks:list[Check]=Field(default_factory=list,max_length=8)
    max_turns:int=Field(default=3,ge=1,le=20)
    max_seconds:int=Field(default=600,ge=10,le=1800)
    approved:bool
    chat_context:str=Field(default='',max_length=12000)
    base_build_id:str|None=Field(default=None,pattern=r'^[a-zA-Z0-9-]{1,80}$')
    base_stamp:str|None=Field(default=None,pattern=r'^[a-f0-9]{64}$')
    checkpoint_on_start:bool=False
    design_research:bool=True
    timed_improvement:bool=False
    allow_feature_additions:bool=False
    focus:Literal['ui','accessibility','reliability','performance']='ui'
    @model_validator(mode='after')
    def approval(self):
        if self.approved is not True or not self.goal.strip():raise ValueError('Approve a nonempty goal before starting.')
        if not self.timed_improvement and (not self.checks or self.max_turns>5):raise ValueError('Regular builds require checks and at most five attempts.')
        if bool(self.base_build_id)!=bool(self.base_stamp):raise ValueError('Select a saved result and its current fingerprint together.')
        if self.base_build_id and self.checkpoint_on_start:raise ValueError('Choose saved result or project files, not both.')
        count=len(self.acceptance_criteria) or 1
        if any(index>=count for check in self.checks for index in check.criterion_indices):raise ValueError('Link checks to existing approved success criteria.')
        return self

class ResumeBuild(Input):
    answer:str=Field(min_length=1,max_length=4000)
    max_seconds:int=Field(default=600,ge=10,le=1800)
    approved:bool
    @model_validator(mode='after')
    def approval(self):
        if self.approved is not True or not self.answer.strip():raise ValueError('Approve a nonempty clarification.')
        return self

class RecheckBuild(Input):
    approved:bool
    max_seconds:int=Field(default=180,ge=10,le=600)
    @model_validator(mode='after')
    def approval(self):
        if self.approved is not True:raise ValueError('Approve rerunning the existing checks.')
        return self

class ConfirmCriterion(Input):
    approved:bool
    evidence:str=Field(min_length=1,max_length=2000)
    @model_validator(mode='after')
    def approval(self):
        if self.approved is not True or not self.evidence.strip():raise ValueError('Confirm the behavior and describe what you checked.')
        return self

class OfferExpectation(Input):
    budget:float|None=Field(default=None,ge=0,allow_inf_nan=False)
    currency:str|None=Field(default=None,pattern=r'^[A-Z]{3}$')
    deadline:str|None=Field(default=None,pattern=r'^\d{4}-\d{2}-\d{2}$')
    deliverables:list[Annotated[str,Field(min_length=1,max_length=100)]]=Field(max_length=6)
    needs_review:bool
class RememberCorrection(Input):
    body:str=Field(min_length=1,max_length=1500)
    expected:OfferExpectation
    reason:str=Field(min_length=1,max_length=1000)
    synthetic:bool=False
    approved:bool
class RetireCorrection(Input):
    root:str=Field(min_length=1,max_length=4096)
    approved:bool

class ChatImport(Input):
    root:str=Field(min_length=1,max_length=4096)
    reference:str=Field(min_length=1,max_length=2048)
    reference_only:bool=False

class ProjectChoice(Input):
    root:str=Field(min_length=1,max_length=4096)
    approved:bool
class ProjectChat(Input):
    reference:str=Field(min_length=1,max_length=2048)

def register(app,controller):
    @app.post('/projects/new')
    def new_project(body:ProjectChoice):
        from backend.projects import create
        return create(controller.store.workspace,body.root,body.approved)
    @app.post('/projects/open')
    def open_project(body:ProjectChoice):
        from backend.projects import register
        return register(controller.store.workspace,body.root,body.approved)
    @app.post('/projects/chat')
    def chat_project(body:ProjectChat):
        from backend.projects import chat_preview
        return chat_preview(controller.codex,body.reference)
    @app.post('/chats/import')
    def chat_import(body:ChatImport):
        from backend.chat_context import local_history,import_context,thread_id
        root=controller.store.workspace.root(body.root)
        thread_id(body.reference) # Reject unsupported links before spawning a process.
        with local_history(controller.codex) as rpc:
            return import_context(controller.store.workspace,root,body.reference,rpc,body.reference_only)
    @app.get('/regressions')
    def regressions(root:str):
        from backend.regression_memory import list_cases
        return {'cases':list_cases(controller.store,root)}
    @app.post('/regressions/{case_id}/retire')
    def retire(case_id:str,body:RetireCorrection):
        from backend.regression_memory import retire
        return retire(controller.store,body.root,case_id,body.approved)
    @app.post('/builds/{id}/corrections')
    def correction(id:str,body:RememberCorrection):
        from backend.regression_memory import save
        return save(controller.store,id,**body.model_dump())
    @app.post('/builds/{id}/audit')
    def audit(id:str):return controller.audit(id)
    @app.get('/builds/config')
    def config():return controller.config()
    @app.get('/builds/demo')
    def demo():
        from backend.creator_checks import demo_root,demo_spec
        root=demo_root(controller.store.workspace.roots)
        return {'spec':demo_spec(root) if root else None,'synthetic':True,'description':'Fictional creator inbox with deliberately flawed starting code. No messages are sent.'}
    @app.get('/projects/versions')
    def project_versions(root:str):
        from backend.project_versions import latest
        return latest(controller.store,root)
    @app.get('/builds/suggestions')
    def suggestions(root:str,base_build_id:str|None=None,base_stamp:str|None=None):
        from backend.check_suggestions import suggest_checks
        from backend.builds import git
        root=controller.store.workspace.root(root)
        target=root
        if base_build_id:
            from backend.project_versions import resolve
            if not base_stamp:raise ValueError('Refresh the starting version before choosing checks.')
            _,target,_=resolve(controller.store,root,base_build_id,base_stamp)
        result=suggest_checks(target)
        from backend.checkpoints import readiness
        return {'root':root,**result,'environment_memory':controller.store.environment(root),**(readiness(target) if not base_build_id else {'ready':True,'checkpoint_available':False,'readiness_message':'Continuing your saved result. New edits in the original project folder are not included.'})}
    @app.get('/builds')
    def builds():return {'builds':controller.store.list()}
    @app.post('/builds')
    def start(body:StartBuild):return controller.start(body.model_dump())
    @app.get('/builds/{id}')
    def build(id:str):return controller.store.get(id)
    @app.post('/builds/{id}/resume')
    def resume(id:str,body:ResumeBuild):return controller.resume(id,body.answer,body.max_seconds)
    @app.post('/builds/{id}/pause')
    def pause(id:str):return controller.pause(id)
    @app.post('/builds/{id}/recheck')
    def recheck(id:str,body:RecheckBuild):return controller.recheck(id,body.max_seconds)
    @app.post('/builds/{id}/criteria/{index}/confirm')
    def confirm(id:str,index:int,body:ConfirmCriterion):return controller.attest(id,index,body.evidence)
    @app.get('/builds/{id}/events')
    def events(id:str,after:int=0):return {'events':controller.store.events(id,max(0,after))}
    @app.get('/builds/{id}/comparison')
    def comparison(id:str,baseline_id:str|None=None):
        from backend.build_comparison import compare
        return compare(controller.store.get(id),controller.store.get(baseline_id) if baseline_id else None)
    @app.get('/builds/{id}/diff')
    def diff(id:str):return {'diff':controller.diff(id)}
    @app.post('/builds/{id}/stop')
    def stop(id:str):return controller.stop(id)
