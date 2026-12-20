# Supervised Build mode (0.2 prototype)

Build mode is opt-in. Prompt Aid owns a bounded Codex worker process, a detached
Git worktree, a persistent event log, and the completion checks you approve. The
existing fast prompt-review skill remains available and never starts a build.

## Start

Use an installed, signed-in Codex CLI (`codex login status`). No separate API key
is required when using its ChatGPT login. Worker usage counts against that account.

```sh
.venv/bin/python -m backend.manage start --root /absolute/clean/git/project
python3 scripts/install-local.py
python3 skill/prompt-aid/review.py build
```

Double-clicking the native app without a review payload opens the same Build
window. A running configured local workspace is required. If the service was
already running before upgrading, stop/start it to load the Build routes. Only
previously configured project roots are selectable.

Describe the change in **What would you like to build?**. Optional instructions
live under **Anything to preserve or avoid?**. **How we’ll check the changes**
suggests named test suites from the selected project. One suite is selected by
default (Python first for mixed projects); select any additional suites you want.
**Show command** reveals the exact command and its source. No commands, imports,
model calls, or dependency installations happen during discovery.

Detection reads bounded `package.json` scripts/lockfile metadata, Python test
settings or a small sample of test files, and Swift package/test directories.
It respects the configured project allowlist and does not follow symlinked
manifests or test directories. This is a best-effort suggestion, not a guarantee
that dependencies are available or that the suite covers your goal. Detected
command checks have a two-minute timeout each. No recognized tests means a clear
explanation; Build will not silently replace testing with an always-passing check.

Drafts save automatically on this Mac, separately for each exact project root,
including the goal, constraints, chat excerpt, limits, starting-version preference,
and check selection. Reopening restores the draft; switching projects restores that
project’s draft. Approval and verification are never saved in drafts. Private draft
files live in `~/.local/share/prompt-aid/drafts` (directory 0700, files 0600).
Historical runs do not overwrite drafts. Choose **New session** to return to the
draft, or retain the historical goal when that project has no saved draft.

Start explains its first unmet requirement beside the approval checkbox. A failed
start is shown there too and requires fresh approval before retrying. Refreshing
checks retains selections that still exist; newly discovered checks are not
silently approved. On reopening, a running session is reattached automatically
(including a run for a different selected project), without starting another worker.

Timed sessions show both time and cycle limits in the main form. They stop at
whichever comes first, or earlier when complete or needing a decision. Regular
build limits and a custom command/file check remain in **Advanced options**.
Commands are executable/argument arrays, not implicitly evaluated shell strings.
Quotes are supported; pipelines need an explicit shell. The native form can
select multiple detected suites or one custom check; the API supports eight.
Check the approval box and choose **Start building**. Editing the goal, checks or
limits clears approval. A readiness message explains a missing Git checkpoint;
**Refresh project checks** rechecks it after you save. Historical builds remain
read-only; **New build from this goal** retains the goal and suggests fresh checks.

The source repository must be clean and have a commit. Prompt Aid never silently
stashes work. It creates a detached worktree under the private data directory;
your original branch and files remain unchanged. Existing `node_modules`/`.venv`
directories may be linked read-only for dependency use. New dependencies are not
installed automatically and direct network access in worker tools is disabled.

## What happens

1. Save the approved goal, constraints, checks, and budgets in SQLite.
2. Create an isolated worktree from the selected source commit.
3. Retrieve at most three relevant starting-code excerpts from that worktree.
4. Probe recognized runtimes inside the same sandbox before starting a worker.
   Missing or blocked runtimes stop as **Blocked by setup**, with zero coding turns.
   Custom executables have availability checked; unknown flags are never guessed.
   Then start a Codex CLI turn with the approved scope and stream structured progress.
5. Independently run the approved checks, including command checks inside a named
   Codex filesystem/network sandbox. A worker's “done” statement is insufficient.
6. If a check fails, send its bounded output back as evidence for a targeted retry.
   Identical failures with unchanged diffs stop the loop. No evaluator model is
   called while the worker is making progress.
7. Passing checks produces **Needs review** and a diff preview for your review.
   This is evidence for the criteria you selected, not proof of all possible
   behavior or semantic correctness. Nothing is automatically committed, merged,
   pushed, deployed, or sent to another person.

Each worker turn is a new ephemeral CLI process that sees the same approved goal,
current worktree, and latest failure evidence; this prototype does not control an
existing GUI chat or replay all of its conversation. Model/tool-output text is
untrusted evidence. The controller does not persist reasoning events. Structured
summaries, test output, usage counts, goals, and changes are retained locally.

## Controls and persistence

- **Stop build** cancels the active process group and prevents another turn. It
  retains completed edits in the worktree; it does not roll back completed actions.
- A watchdog kills the owned worker/check process if the controller exits or its
  deadline expires. Restart marks interrupted sessions as needing input; it never
  automatically resumes them. Storage has one process owner.
- Questions pause execution. If approved turns remain, enter a clarification and
  approve continuation; the same worktree is retained. The original goal/checks
  stay fixed. A fresh time allowance is explicitly approved by that action.
- The default budget is three worker turns and ten minutes. UI limits are one to
  five turns and one to thirty minutes. Per-command checks also have a timeout.
- The UI prevents closing an active build window before Stop. A normal app quit
  requests Stop and waits for confirmation; force-killing only the UI does not
  stop a service-owned build. Its configured budgets still apply.
- **Previous builds** shows project-scoped records. Diff previews are bounded;
  inspect the retained worktree for large/binary changes. No destructive cleanup
  runs automatically. Remove an unwanted worktree with Git only after review.

The named `promptaid` profile extends Codex's workspace profile, limits command
reads/writes to the worktree, approved temporary/dependency paths and runtime
resources, denies common credential paths, and denies direct tool network access.
The CLI/model transport and Git/worktree orchestration run outside that subprocess sandbox. Custom executables,
project tests and Codex are trusted runtime dependencies, not an isolated VM.
Managed Codex policy can reject the profile; the controller fails rather than
falling back to unrestricted execution. Supported CLI behavior was checked using
`codex exec --help`, `codex sandbox --help`, and the official
[permission-profile documentation](https://learn.chatgpt.com/docs/permissions).

## API

All routes use the existing private loopback bearer authentication and reject
browser-origin requests. There is no MCP tool for silently approving a build.

| Route | Purpose |
|---|---|
| `GET /builds/config` | Allowed roots and worker availability |
| `GET /builds/suggestions?root=...` | Read-only suggested checks and Git readiness for one allowed project |
| `GET /builds` | Recent builds within configured roots |
| `POST /builds` | Explicit approved specification and limits |
| `GET /builds/{id}` | Current state and check outcomes |
| `GET /builds/{id}/events?after=...` | Bounded structured events |
| `GET /builds/{id}/diff` | Bounded tracked/untracked diff preview |
| `POST /builds/{id}/stop` | Cancel without a next turn |
| `POST /builds/{id}/resume` | Explicit clarification with time allowance |
| `POST /builds/{id}/recheck` | Approved runtime/check rerun in retained worktree; no coding worker |
| `POST /builds/{id}/criteria/{index}/confirm` | Explicit user observation for one approved success criterion |

Build records live in `<data>/builds/builds.sqlite3`; worktrees and worker reports
live in `<data>/builds/<id>/`. Treat these as private project data. Current memory
is the approved specification, progress/check history, current worktree,
project-scoped prior builds, and the latest environment/check outcomes per project. Automatic cross-build preference learning, model
weight updates, continuous screen recording, autonomous visual evaluation, and
auto-merge are not implemented in this first version.

## Verification

```sh
.venv/bin/python -m unittest discover -s test -p 'test_builds.py' -v
swift test
# Opt-in: uses the signed-in Codex account on a disposable local fixture:
.venv/bin/python scripts/smoke_build.py
```

The real smoke test fixed a broken addition function in a detached worktree and
passed an independent sandboxed unittest, while the source fixture stayed broken
and unchanged. Controller tests additionally exercise correction, stalls, budgets,
questions/continuation, cancellation, authentication, project isolation, unsafe
check paths, restart behavior, and controller-death watchdog cancellation.

### Review startup check

Build has its own `PromptAidBuild` executable; review payloads continue through the
small `PromptAid` executable without loading the Build UI. A five-launch local
check measured 650 ms for the first launch and a 364 ms warm median (374, 377,
354, 347 ms). This measures a prepared JSON payload to first window display plus
the next main-queue turn, at 5 ms polling resolution; host LLM/preparation latency
is excluded. Earlier optimized-review measurements were roughly 659 ms first and
332 ms warm, so these samples support preserving startup behavior, not a new
speedup claim. Raw measurements are local at
`/tmp/prompt-aid-split-review-launch.json`.

## Goal-specific evidence and outcomes

**What should be true when finished?** accepts up to twelve observable success
criteria, one per line. If blank, the approved goal is the criterion. These are
fixed with the approved build specification. Regression-test commands and worker
reports cannot confirm them automatically. After the checks pass, describe what
you observed and choose **I checked this behavior** for each criterion. This is
explicit human confirmation, attributed to you, not an autonomous UI test. For a
clipboard change, test the actual copied text and confirmation message.

- **Needs review:** tests passed but behavior is unconfirmed, or execution ended
  before enough evidence was collected.
- **Blocked by setup:** a runtime/check could not execute. Stop correction loops;
  do not ask a worker to “fix” a feature because its environment is unavailable.
- **Verified against approved criteria:** automated checks passed and you supplied
  observations for every approved criterion. This is scoped evidence, not proof
  of universal correctness, and never applies or merges the changes.
- **Stopped:** explicit cancellation; work already completed is retained.

The controller records bounded content snapshots before and after checks.
A file change during the checks prevents confirmation until a clean recheck. Confirmation
requires the same snapshot, and verified results become **Needs review** if the
worktree changes. Up to 500 changed/untracked files, 2 MB per file and 20 MB total
can be snapshotted; larger work requires review rather than a verified label.
Dependency symlinks are excluded; this does not continuously monitor ignored
dependencies or externally changing services.

**Recheck only** explicitly reruns the existing approved checks for up to three
minutes, in the same retained worktree, without any coding/model call or extra
worker turns. It resets manual confirmations. Fix setup first or start a new
build from the same goal; rechecking never installs dependencies or changes the
approved test command. Historical sandbox failures also display **Blocked by
setup** without rewriting their original event history.

Installed Python.org framework versions and selected Homebrew runtime formulas
are added as narrowly scoped read-only resources, so a linked `.venv` can load
its shared library. Network remains disabled, credential-path rules remain, and
there is no unrestricted fallback. Runtime probes are repeated each run: the
SQLite `environment_memory` table remembers project-scoped outcomes for display,
not permission grants or stale “safe to skip” decisions. Python/Node/Swift probes
check runtime availability, not the completeness of every project dependency.

A real retained Copy prompt build originally could not start Python because its
framework library was blocked. With the runtime resource fix and direct installed
macOS tools on PATH, **Recheck only** ran the same 50-test command in about 7.5
seconds: 49 passed, one opt-in model test skipped. No coding/model call was made;
the result correctly stayed **Needs review** pending clipboard interaction checks.
Direct tool paths avoid repeated xcrun shim attempts to write a shared temp cache;
they do not broaden temporary-directory permissions.

## Results panel

The native Results panel presents one outcome summary, a visible Before/After
comparison when recorded snapshots exist, and a separate human review checklist.
Past runs are dated to distinguish repeated goals. Source examples show expected
and actual values; viewing or switching them never starts a worker.

**Technical details** retains the worktree path, environment diagnostics, full
check results, logs, code diff, AI report, usage metrics, advanced comparisons
and saved intermediate attempts. **Run checks again** remains an explicit action;
**Confirm this item** still requires an observation and the existing freshness
checks. No verification state or approval rule is changed by the presentation.

Design review followed Unslop by [Damir Sokolovsky (@heydamir)](https://heydamir.design/unslop),
CC BY 4.0: native neutral surfaces, clearer grouping and copy, with meaningful
Before/After results carrying the visual emphasis.

## Check strength and project corrections

For protected creator-offer checks, **Results → Make your checks better** has two
small tools. Generic command/file checks keep their existing behavior.

**Check strength** feeds the validator a source-backed valid control and ten known
bad outputs (with all four rules selected): altered or invented budgets,
currencies and deadlines, missing evidence, an invented deliverable, a changed
review flag, and a wrong message ID. The control must pass and the bad outputs
must fail. Only selected rules are audited. New runs/rechecks record this audit;
**Test these checks** can audit an older frozen pack without running a model or
changing its recorded extractor results. A successful audit is finite evidence
about the validator, not a confidence score, an extractor test result, or a claim
that arbitrary test suites/UI behavior are covered. It does not replace manual
review or automatically verify a goal.

**Remember a correction…** asks for the complete source message, the expected
budget/currency/deadline/deliverables/review flag, and why it matters. Blank scalar
fields mean unknown. Facts must be present literally in the source, dates must
be valid ISO dates, and amounts must be finite. The user must approve the label;
editing any field clears approval. This records a user expectation, not an
independently established truth or model-weight update.

Cases persist in the private `builds.sqlite3`, keyed by the allowlisted canonical
project root. Up to four active cases per project, 1,500 source characters each,
keep the packs, extractor output, and recorded history bounded. Identical labels
are idempotent; conflicting expectations for the same source are rejected.
**Retire correction…** asks for confirmation and removes it from future packs.
It preserves the stored record and all historical snapshots.

Only **new runs using creator-offer checks** copy active cases into their protected
frozen pack. Duplicate bundled examples are not counted twice. Hashes cover the
exact combined source and expectations; coding workers cannot modify that pack.
Recheck, replay, and retiring/saving corrections never change an old pack.
Sources/expected results may reach the coding worker as bounded failure evidence;
the save form explains this before approval. Cases stay local until used that
way, and can contain real user data, so the UI does not label all packs fictional.
Models remain optional for Review; neither auditing nor saving a correction calls
an LLM. Run/Cancel/Stop, source freshness and per-project access remain unchanged.

Authenticated local API additions:

- `POST /builds/{id}/audit`: audit that run's frozen offer pack; no AI call.
- `GET /regressions?root=...`: active cases for exactly one allowed project.
- `POST /builds/{id}/corrections`: `{body, expected: {budget, currency, deadline,
  deliverables, needs_review}, reason, synthetic, approved: true}`. Root comes
  from the saved run, never from a model-supplied destination.
- `POST /regressions/{case_id}/retire`: `{root, approved: true}`.

Native/TypeScript clients bound JSON responses to 1 MB to accommodate saved case
snapshots. This is an input-size bound, not unlimited history: six attempt
snapshots, four extra cases, and existing output/event caps still apply.

## Import context from a Codex chat

Open **Use a Codex chat (optional)** in the build form. Paste a local chat UUID
or a `codex://threads/<UUID>` link and choose **Import chat context**. The app
shows an editable excerpt and warnings before anything is sent to the coding
worker. You can remove it, edit it, or paste relevant context manually. Editing
context clears build approval; importing does not start a build or an AI turn.
The reviewed excerpt is frozen in the saved build specification and reused for
its correction turns. Current goals/constraints take priority, and file claims
must be checked against the current worktree.

The bridge uses the installed Codex CLI's app-server protocol: `initialize`,
`thread/read`, `thread/items/list`, with `thread/turns/list` as an older-version
fallback. It never calls resume, turn/start, tools, or message-sending methods.
A dedicated stdio process is closed after import; no socket is exposed. Incoming
server action requests are rejected. No raw Codex database or credentials are
scraped. Chat URLs are parsed locally, never fetched; arbitrary website URLs,
cloud task IDs, and inaccessible chats fail with a manual-paste fallback.

By default, the chat's canonical working directory must equal the selected,
allowlisted project. A different project's chat is rejected before loading its
messages. **Use as reference from another project** explicitly permits text-only
reference import: the selected build project and its file/index boundaries stay
unchanged. No files from the source project are opened or indexed. Treat that
text as historical reference, not authority to work outside the approved goal.

Imports contain saved user/assistant text only. Reasoning, commands/tool output,
images, attachments and unsaved/live updates are excluded. A maximum of four
50-item pages, 3,000 characters per message, 12,000 total context characters,
4 MB protocol output, and a 15-second process deadline keep imports bounded.
Truncation/older-history omissions are disclosed. Empty/unavailable history does
not silently become a complete history summary. Chats available only on another
host or with an unsupported Codex version require manual pasting.

`POST /chats/import` accepts `{root, reference, reference_only: false}` behind the
existing loopback bearer authentication and Origin rejection. Its response
contains title, thread ID, source/target roots, editable context, snapshot time,
partial-history flag and warnings. `POST /builds` accepts optional `chat_context`
(up to 12,000 characters). Clients must show the text and obtain normal build
approval before sending it to the coding worker. `PromptAidClient.importChat`
provides the typed equivalent; cross-project reference import defaults off.

This import form copies context into Prompt Aid's supervised isolated build.
To post a request in the original conversation, use the native review/skill
dispatch workflow below.

Protocol reference: [Codex app-server history methods](https://learn.chatgpt.com/docs/app-server).


## Send an approved request to an existing Codex chat

Invoke the Prompt Aid skill in Codex with the destination link and request, for
example: `$prompt-aid Send to codex://threads/<chat-id>: improve the frontend`.
The native review opens immediately. Its **Send to** field shows the linked
chat; the request stays editable. You can also paste a chat link into that field,
or clear it to run in the launching chat. Invalid links disable Send, and Cancel
returns no prompt or destination. No message is sent while preparing a review.

After **Send to linked chat**, the launcher returns `run_in_thread`, the exact
edited prompt, and the chosen UUID. The skill uses the host's supported
`send_message_to_thread` tool once. If the destination is the launching chat,
it executes the approved request there instead of posting back to itself. The
original chat keeps its history, workspace, model and execution settings.
A rewritten pending payload cannot silently change a preset destination; the
user can explicitly change the field in the ready review window.

This route requires an active Codex host with chat tools. Opening the app alone
or using a generic CLI host does not create that capability. When unavailable,
the skill reports the limitation and provides the reviewed text. It does not
fork a replacement chat, launch a competing worker, or retry an uncertain send.
A linked request runs directly in the original workspace. Review and Cancel are
controlled by Prompt Aid; once sent, execution, Stop and further permissions are
controlled in Codex. Prompt Aid does not label its result independently verified.
The existing isolated Build mode and its separate Run/Stop/check controls remain
unchanged.

Why use the host: a saved chat can still have a desktop writer while idle. A
separate app-server may reject `thread/resume` with an active-writer error.
The host tool sends through the owning client rather than competing for that
writer or importing a truncated copy of the conversation. The implementation
was validated against an already-open chat; the live request arrived in that
same history and produced new frontend edits with syntax/whitespace checks.

Optional native payload fields are `targetThreadID` (UUID) and
`targetThreadTitle` (up to 200 characters). Open/publish retain the original
request, project and preset target UUID. The native user choice can return:
`{"action":"run_in_thread","threadId":"<uuid>","prompt":"<exact edited text>"}`.
A blank destination returns the existing `run` action. Both use the same
private temporary review and cleanup flow; basic review needs no optional model
or local service. Tool-specific authorization rules still apply.

## Timed improvement sessions

Enable **Timed improvement session** in Build, choose a focus and a time ceiling
(1–30 minutes), then review the goal, constraints and checks before starting.
The session uses the signed-in Codex CLI. It does not require a separate API key.

The controller runs baseline checks, asks a separate read-only evaluator/planner
for one focused improvement, then starts the builder in an isolated Git worktree.
After each change it runs the selected checks and asks the evaluator what to do
next. Passing checks alone does not end the loop. It finishes early when useful
in-scope work is complete, pauses for missing information or permission, and stops
on the time ceiling, cycle cap or lack of progress. The evaluator is advisory;
its file observations are not browser testing or proof that a UI looks good.

The deadline covers setup, agents and checks. **Pause** interrupts the owned
process; **Continue with remaining time** retains both the worktree and unused
budget. **Stop** ends the session. Restarting the service never resumes execution
automatically or resets the time budget. A maximum of 20 builder cycles provides
an additional bound; the native default is six. No unrelated features are allowed.
**Allow small feature additions within this goal** permits additions only inside
the approved goal. Installed UI-polish guidance is supplied for design focus;
the interface reports guidance provided rather than claiming every instruction
was used. Agent calls add latency and token use: this mode is useful for iterative
work, and a single direct request remains faster for a tiny edit.

Original source files stay untouched. Open the retained **result folder** to inspect
and run the changes. Existing projects can use a clean Git state or **Create checkpoint & start** for current unsaved work.
Checks are optional only for timed sessions, and sessions without checks remain
unverified. Automated passes still require human confirmation of the requested
behavior. Changes are never automatically merged, pushed or deployed.

### Project selection

The Project menu includes **Start a new project…** and **Paste a Codex chat…**.
A new project creates a new folder, README, ignore rules and initial Git checkpoint;
it never overwrites an existing folder. Approved projects persist in the private
local SQLite registry across service restarts.

Pasting a chat first previews its title and project folder without registering
anything. You can choose a different Git root. Approving **Use this project** adds
that exact folder and imports a bounded, editable history excerpt. Review the
excerpt before starting. History is untrusted reference material; the current
goal and constraints take priority. Timed agents work in a separate worktree and
do not post into the original chat. The existing Review **Send to linked chat**
route remains available for Codex-managed execution in that chat; its execution
is separate from this controller's timer.

## Automatic design ideator

For timed sessions with **Design & usability** focus, **Research design references**
is on by default. The read-only ideator inspects the project, uses Codex's built-in
live web search for relevant public references, and selects a coherent direction
and relevant installed design skills. It makes taste decisions automatically:
there is no intermediate design-approval step. Your approved goal, constraints,
feature scope, Pause and Stop still apply.

The design brief, priorities, sources and limitations appear in Results. The same
brief reaches the builder and each evaluator so successive improvements share a
direction. Resume reuses the saved brief. Research receives at most 30% of the
remaining session time, capped at 90 seconds and reserving at least 15 seconds for
implementation. Timeout or unavailable search falls back to local guidance; it
does not hold the whole session hostage. Disable research for a faster local-only
session. Research and all agent calls share the original timer and cancellation.

Only the ideator enables web search; builder/evaluator web search is explicitly
disabled and command networking stays disabled. Queries are instructed to use
generic product/category terms rather than private code, paths or chat excerpts.
Pages are untrusted reference data and source links are model-selected, advisory
references—not independent proof of a design claim. Web activity is recorded;
if no activity is observed, returned links are omitted. The brief never claims
rendered visual testing: the current evaluator checks files and approved checks,
not automatic browser screenshots. Visually inspect the result yourself.

Skill discovery is deliberately local: known design skill folders (`unslop`,
`frontend-design`, `web-design-guidelines`, `accessibility`, `webapp-testing`) under
`~/.codex/skills`. Only existing nonsymlink SKILL.md and bounded Markdown references
are provided read-only; scripts and remote skill installers are not executed.
Remote guidance may inform design references, but is never silently installed.
Unslop is by Damir Sokolovsky and remains in its original installed location with
its CC BY 4.0 attribution. No skill content is copied into this repository.

The research command explicitly sets [`web_search="live"`](https://learn.chatgpt.com/docs/config-file/config-reference#web_search);
other agent roles set it to `disabled` rather than inheriting CLI defaults.


## Create checkpoint & start

If the selected Git project has unsaved changes, the start action becomes
**Create checkpoint & start** after you approve the goal. It saves tracked and
non-ignored files to a local starting snapshot, then runs the session in a detached
worktree based on that snapshot. No manual commit or stash is required. Ignored
files are excluded; existing dependency directories retain their read-only sharing
behavior.

The snapshot uses a separate temporary Git index and a private
`refs/prompt-aid/checkpoints/<run-id>` ref. It does not move your branch, change your
staged selections, alter working files, run commit hooks or push anything. The run
records its checkpoint commit/ref for recovery. A repository with no first commit
can also be checkpointed without moving its source branch. Conflicted Git indexes
and unsaved submodule changes need resolution first. Edits detected while capturing
the snapshot abort preparation and ask you to retry. Checkpoint work shares the
session deadline and Stop control. Normal clean-project starts keep their existing
behavior, and API callers must explicitly send `checkpoint_on_start:true` to start
from unsaved work.

A folder containing separate nested Git projects is not a valid checkpoint target.
Use **Project → Choose project folder…** to select the actual repository. Failed
sessions show **Not running**, their failure reason and **Edit & retry**, and do
not display a frozen remaining-time clock.

Time and cycle ceilings are reported separately as **Time limit reached** or
**Cycle limit reached**, with confirmation that retained changes are saved for
review. Reaching a limit is not displayed as a conflict or generic failure.
A proposed next step after a limit is explicitly marked **not started**.

## Browser testing capability

The isolated coding worker currently has no managed browser renderer. On macOS,
headless host Chrome attempts can abort during application registration and show
native crash dialogs. Builder, evaluator and ideator receive an explicit capability
limitation: do not launch host browsers, retry alternate headless flags, disable
browser sandboxes, or require browser-only verification in subsequent cycles.
Source checks and approved tests remain available. Visual behavior must be labeled
unverified and reviewed separately. This guidance is a model instruction, not an
OS-level execution prohibition or a replacement browser renderer. Existing sandbox
permissions stay unchanged. No browser settings or crash-reporting controls are
changed. A proposed additional native execution filter was discarded after a
runtime probe showed it prevented ordinary nested Codex sandbox startup.


## Project versions and cumulative sessions

The build form now shows **Starting version**. When this exact project has a saved
result, **Latest saved result** is selected by default. **Continue from latest
result** snapshots that result into a new isolated worktree, including all earlier
improvements. Each session records its parent result and starting fingerprint.
Previous results and original project files stay untouched. A time/cycle-limited
result can be continued in a new session with a newly approved goal and budget;
its previous verification is never inherited as a pass.

Select **Project files · start fresh** explicitly to begin from the current files
in the original project folder. The form warns that saved Prompt Aid improvements
are excluded in this mode. Conversely, continuing a saved result excludes newer
external edits in the original project. Refreshing updates the candidate and
checks, and clears approval. If the latest result is missing or cannot be safely
snapshotted, the app blocks continuation and does not silently choose an older
result or reset to project files. Checks are discovered from the chosen starting
files, rather than the original checkout. The selected project is remembered
between app launches.

Each results screen identifies **Started from project files** or **Continued
from [saved result]** and displays its result folder. **New session** defaults to
the latest available result. These saved versions are not automatically copied
into the original checkout, merged into a Git branch, pushed, or deployed. Opening
the original project still shows its own files; **Open result folder** opens the
actual generated version. This change addresses continuity and visibility; review
and publishing remain separate explicit actions.

API integrations use `/projects/versions?root=…` to select a saved result, then send
its `id` and `stamp` as `base_build_id` and `base_stamp` in an approved start request.
A stale fingerprint, active parent, other project's result or arbitrary directory
is rejected. Legacy requests without a base continue to mean project files; the
native app always makes the chosen basis explicit.
