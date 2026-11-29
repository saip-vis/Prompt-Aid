# Prompt Aid local TypeScript client

For a Node.js/desktop integration with the authenticated Python service:

```ts
import {PromptAidClient} from './client.js';

// Read these from the owned private connection/token files in your local host.
const client = new PromptAidClient(localServiceURL, privateToken);
const {builds} = await client.listBuilds();
const run = await client.getBuild(builds[0].id);
const evidence = await client.comparison(run.id);
const updates = await client.events(run.id, 0);
```

`startBuild` requires an explicitly approved specification; `recheck` requires
explicit approval, and neither is implied by listing or replay. `stop` cancels the
owned work. Starting/checking operations run as existing Python background jobs.
The client does not start a daemon, load models, persist tokens, send emails or
connect to external hosts. Keep tokens in the local host; the service rejects
browser-origin requests, so this is not a browser frontend SDK.

Run `npm run test:sdk` to type-check the source and exercise transport/approval
rules. Output and `.d.ts` declarations are generated under ignored `.build/typescript`.

For protected offer checks, `auditChecks(run.id)` tests known wrong and valid
outputs without a model call. `corrections(root)` lists project-scoped saved cases.
`rememberCorrection(run.id, {..., approved: true})` stores a source message,
expected offer, reason and fictional-data flag; `retireCorrection(id, root,
{approved: true})` removes it from future packs. Saving never changes a past
run's frozen examples. See [check strength and corrections](../../docs/build-mode.md#check-strength-and-project-corrections).
Responses have a 1 MB bound; no token is sent outside the configured loopback host.

`importChat(root, reference)` reads a bounded saved Codex chat excerpt without
starting a model or sending to the original chat. Cross-project import defaults
off; use `{referenceOnly: true}` only after an explicit user choice. Show and
allow edits to the returned text before passing it as `chat_context` in an
approved build specification. See [chat import scope](../../docs/build-mode.md#import-context-from-a-codex-chat).

Timed sessions use `startBuild({...spec, timed_improvement:true, focus:'reliability',
allow_feature_additions:false, max_seconds:300, max_turns:6, approved:true})`.
Use `pauseBuild(id)`, `resumeBuild(id,{answer:'Continue the approved work.',approved:true})`
and `stop(id)`. Resume cannot increase the original timed budget. `createProject`
and `openProject` require explicit approval; `projectFromChat` only previews chat
metadata. Import its history separately with `importChat` and review that excerpt.
Timed work runs in a separate worktree, not in the referenced desktop chat.

`design_research:true` (default) enables automatic ideation for timed `focus:'ui'`
sessions. Set it to `false` for local-only design work. `payload.design_brief`
contains the saved direction, priorities, selected local skills, advisory source
links and research limitations. No additional design approval is required.

Use `checkpoint_on_start:true` with the already-approved build specification to
save current tracked/non-ignored files as a local starting snapshot. This leaves
the source branch, staged changes and working files unchanged; no push occurs.


To continue cumulative work, call `projectVersions(root)`, review `latest`, and
start with `base_build_id:latest.id` and `base_stamp:latest.stamp`. Do not combine
these with `checkpoint_on_start:true`. The prior result stays unchanged and the
new session gets its own worktree and verification evidence. Refresh before
approval when the result fingerprint changes. An omitted base starts from the
original project files for API compatibility.
