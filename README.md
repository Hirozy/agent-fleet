# Agent Fleet

Agent Fleet brings local herdr-core coding agents into Emacs. Core owns terminals,
processes and reported status. Emacs provides launch, prompts, attention,
terminal attachment, code review and finished-history cleanup.

On your desktop, you can use **Emacs**, [Herdr](#show-fleet-agents-in-herdr-app)
and [Rex](#open-an-agent-in-rex) at the same time. All three share the same
agent session, so you can send a prompt in one app and follow the output in another.

For remote control, use the [Herdr app](https://herdr.dev/mobile/) on iOS or
Android to connect over SSH to the machine running Core. If you attach the
agent to Rex, you can also open its terminal in the
[Rex app](https://apps.apple.com/us/app/rex-by-superlogical/id6813649254)
on iPhone or iPad.

![Agent Fleet in Emacs showing atlas-api and atlas-web, with agents grouped under their main checkouts and three linked Git worktrees](docs/images/dashboard.png)

*Two projects and three linked worktrees with sample agent statuses.
The selected agent, `retry-client`, runs in the `retry-policy` worktree of `atlas-api`.
All screenshots use the [`modus-vivendi-tinted`](https://protesilaos.com/emacs/modus-themes) Emacs theme.*

## Requirements

- Emacs 29.1 or newer.
- herdr-core `hc` 0.1.17 or newer with protocol generation 1 and the required
  methods. The checked-in schema is from 0.1.17.
- **[Ghostel](https://github.com/dakra/ghostel) and its native module are required.**
- A coding-agent CLI available to Core.

Optional integrations include Magit for code review, Consult for agent
selection and the local Rex CLI for a second interactive viewer.

A terminal can be live while its program reports `done`. Programs without
OSC 7501 reports display `unreported`; Fleet never infers status from text.
Missing status does not remove an agent from Fleet. Wait reasons are preserved:
a timeout, blocked status or process exit is not presented as successful work.

See [provider status setup](docs/PROVIDERS.md) for the checked Claude Code,
Codex and Pi versions, native reporting conditions, first-run setup and the
limits of the validation performed. No additional Fleet status hooks are needed
for the native implementations described there.

## Installation

Install Ghostel and its native module first. Fleet looks for `hc` on Emacs's
`exec-path`. If needed, set `herdr-core-executable` to its absolute path.

Run `make autoloads` after updating a source checkout, then load the generated
autoload file through your package manager or configuration.

```elisp
(add-to-list 'load-path "/path/to/agent-fleet")
(load "/path/to/agent-fleet/agent-fleet-autoloads.el")
;; Uncomment if hc is outside Emacs's exec-path.
;; (setq herdr-core-executable (expand-file-name "~/.local/bin/hc"))
(global-set-key (kbd "s-d") #'agent-fleet)
(global-set-key (kbd "C-c P") #'agent-fleet-prompt-dwim)
(global-set-key (kbd "C-c F") #'agent-fleet-send-file)
```

Fleet installs no global bindings. With the bindings above, `s-d` opens
Dashboard from any view, including terminal input mode. Remove the old
Fleet prefix binding from your configuration when upgrading.

| Editor buffer | Dashboard | Action |
|---|---|---|
| `C-c P` | `P` | Draft a prompt with the file path and selected code |
| `C-c F` | `F` | [Attach a local file](#local-file-attachments) to a prompt |

Dashboard and other Fleet views open in the selected Emacs window without
creating a frame or split.
`q` / `C-g` restores the preceding buffer, point and scroll position. Each
window retains its own return path. Details, output and other Fleet views
opened from Dashboard return one step at a time. Successful attachment replaces
the review with the selected terminal; failed navigation keeps the review.
Existing terminal clients remain alive while hidden, retaining their PTY size.
Returning to Dashboard preserves the selected agent across background refreshes
and reordering. If that row disappears, selection moves to a remaining agent.

## Connect

The first operation connects using `hc connect`. By default hc may start Core;
set `herdr-core-auto-start` to nil to require an existing socket.

Configure `herdr-core-session` (default `"default"`) and optionally
`herdr-core-socket`. Endpoint precedence is explicit socket, `HC_SOCKET`,
then the standard session socket under the XDG runtime/state directory.
If Core's config.toml specifies a custom socket, configure the same path
in `herdr-core-socket`.

The executable and subprocess environment are captured at connection time.
Reconnect and attach use that same endpoint. Configuration changes apply after
an explicit disconnect/reconnect. `M-x herdr-core-disconnect` detaches Fleet;
it does not stop Core or any program. No Fleet command stops the Core server.

## Start and adopt agents

`M-x agent-fleet-start` asks for a command or [template](#herdr-core-templates)
and a working directory, then attaches after successful startup. Interactive Project launch
(`agent-fleet-start-for-project`, including Projectile bindings) uses the same
flow, defaulting to the current checkout root. The default agent name comes from
the checkout's directory name, even when starting in a subdirectory. For example,
starting in `worktrees/auth-fix/src` gives `auth-fix`. Outside Git, Fleet uses the
Project root's directory name, or the working directory's name when there is no
Project. Fleet normalizes the name for Core and adds a suffix on conflict.
Names are display labels, never identity.
Type commands with spaces and quoted arguments normally; `TAB` completes command
and template choices. For example, `sh -c "sleep 60"` keeps `sleep 60` as one argument.
Shell operators require an explicit shell command.
Generated names begin with a letter or digit and avoid terminal-ID forms such
as `t7`. For example, `.emacs.d` becomes `emacs-d`; a directory with no usable
characters falls back to `agent`. Conflict suffixes stay within Core's 32-character
limit. Explicit names are checked by Core and its rejection is preserved.

Press `N` in Dashboard or its `h` menu to start an agent. Choose a command or
template in the minibuffer, confirm the directory, then launch and attach. Both prompts
offer defaults, so `N RET RET` repeats the last command in the Dashboard context.
The name is generated automatically. Dashboard uses the selected local agent's
working directory, falling back to the directory from which Dashboard was opened.
Only existing local directories are accepted. `C-g` at any prompt starts nothing.
Press `C-u N` to also choose a name, supply an initial task for a template
and decide whether to attach or stay in the background. No form buffer
opens. A pending launch prevents accidental duplicate submission from that view.
If you leave the initiating window while waiting, the agent starts without
taking focus. Failed attachment never launches again; use `RET` on the new agent.
Launch outcomes and original errors are retained in `agent-fleet-control-results`.

`agent-fleet-start-form`, or a prefix argument to `agent-fleet-start`, still
provides an explicit editable form for callers who want it.
Choose a configured agent with its button, use **Choose command / template**
(`C-c C-p`) for completion, or edit the command directly. **Browse directory**
(`C-c C-d`) opens directory completion. The form remembers the last command;
name and initial template task are optional.

**Start & attach** (`C-c C-a`) launches once and enters the new terminal if the
form is still selected in the focused Emacs frame when Core acknowledges it. **Start in background**
(`C-c C-c`) keeps the result in the form. After success, the same `C-c C-a`
attaches without launching again. If you leave the form while waiting, the
result is retained without taking focus. A failed initial template message or
failed attach stays visible; neither causes another launch. `C-c C-k` returns
to the preceding view from any field. Closing does not cancel a pending request.
Local input errors detected before dispatch leave the fields editable so they
can be corrected. For a definite Core rejection, **Edit request** (`C-c C-e`)
unlocks the existing fields for correction and an explicit new submission.
Uncertain results remain locked; inspect Dashboard before starting again.
`agent-fleet-start-for-project` starts at the current checkout's project root.
Inside a linked worktree it stays in that worktree, never switching to the
primary checkout used for Project grouping. The ordinary start command defaults
to the current buffer's working directory; Dashboard `N` retains the selected
agent's exact working directory, including subdirectories.

```elisp
(agent-fleet-start '("claude") :cwd "/path/to/code")
```

This call returns an asynchronous request ID. Fleet starts independent root
terminals with Core recovery enabled (`keep=true`), even without Herdr App.
After unexpected program loss, Core may resume the agent or open a shell.
Normal exits and explicit kills are final. Fleet retains finished terminal
records and output for review until cleanup (`rm=false`).

If Core could not deliver the first message, Fleet reports the failure and
leaves the program running. Inspect Details and open Prompt to submit again.

Fleet marks its agents with `fleet.role=agent`. Use `agent-fleet-adopt` to
adopt a local Core terminal, or set the label through Core. Descendants of
adopted agents appear as helpers unless explicitly marked as agents.
A missing status does not mean a terminal is safe to discard.
Agent selection and adoption show names, addresses and
status, and pin the offered terminal identity before the selection prompt opens.
If Core or the terminal changes while choosing, the subsequent operation rejects
that stale choice instead of acting on a replacement with the same address.

Core records parent relationships. Fleet only reads them for details and
termination impact; there is no separate Fleet Task lifecycle.

### Herdr Core templates

A [Core template](https://github.com/herdrdev/herdr-core/blob/master/docs/templates.md)
saves a launch command and optional opening instructions. Fleet reads the
template list from Core each time you choose a command. No changes to
`agent-fleet-commands` are needed.

#### Resume the latest conversation with `codex-last`

Save the following as `~/.config/herdr-core/templates/codex-last.md`, creating
the directory if needed. If Core uses `XDG_CONFIG_HOME`, put the file under
`$XDG_CONFIG_HOME/herdr-core/templates/`. The filename supplies the template name.

```markdown
---
description: Resume the latest Codex conversation in the selected directory.
command: codex --no-daemon resume --last
---
```

1. Run `hc templates` and check that `codex-last` appears.
2. In Dashboard, press `N` and select `template: codex-last`.
3. Choose the working directory of the conversation you want to resume.

[Codex](https://developers.openai.com/codex/cli/reference/) uses `resume --last`
to select the most recent interactive conversation for that directory.
`--no-daemon` runs Codex under Core without the shared Codex server.
The empty template body lets you resume without sending a message. To send
an initial task, use `C-u N` and enter it when prompted.

This starts a new Core terminal. To return to an agent that is already
running, select its Dashboard row and press `a` instead.

From a shell, run `hc run --bg --keep --label fleet.role=agent codex-last`
in the desired directory. The label makes the terminal visible in Fleet.

From Lisp, pass the template name directly. Omit `:task` to resume without
sending a prompt.

```elisp
(agent-fleet-start '("codex-last") :cwd "/path/to/code"
                   :task "Review the changes without editing.")
```

### Open an agent in Rex

Put `rex` on Emacs's `exec-path`. In Dashboard, select a running agent and
press `r` (**Attach in Rex**). You can also run `M-x agent-fleet-attach-rex`
from an attached terminal or Details. From a regular buffer, the command
prompts for a live Fleet agent.

The first press of `r` opens a Rex window running `hc attach`. Press `r` again
to focus the same terminal, even after restarting Emacs, renaming the Rex
window or splitting it. Your Emacs window stays in place.

Fleet finds or creates a local Rex session named after the Project. The main
checkout and linked worktrees share a session. Each window starts in the
agent's actual working directory. Agents without a Project share `No Project`.

Fleet looks for a matching Rex block label only in that session. Closing
the block, changing its label or moving it to another session lets the next
`r` open a new viewer. Older viewers without a Fleet label stay untouched.

To open new agents in Rex automatically, enable this option (off by default).

```elisp
(setq agent-fleet-auto-attach-rex t)
```

Start normally with Dashboard `N`, Projectile or **Start & attach**. Automatic
attachment adds a window labeled `[t7] name` without switching away from the
active Rex window. Background launches, unsent initial tasks and regular
Emacs reattachment skip this step. Lisp callers can pass
`:attach-rex nil` to `agent-fleet-start` to skip it for one launch.

Both viewers share input and terminal size. Switching between differently
sized clients can cause a redraw. Closing a viewer leaves the agent running.

Rex errors leave Emacs attachment and the running agent intact. For automatic
attachment errors, check `M-x agent-fleet-control-results`. If multiple Rex sessions
share the target name, rename the duplicates before attaching. If you set
`REX_SERVER`, use a local Unix socket.

### Show Fleet agents in Herdr App

Enable project spaces with `(setq agent-fleet-herdr-app-spaces t)`.
Each Git checkout gets a desktop Space. Agents started in subdirectories of
the same checkout share its Space. When the main checkout also has a Space,
Herdr App nests linked worktree Spaces beneath it. Fleet's Dashboard groups
all checkouts under one Project. Agents already adopted by the app keep their
existing placement. Outside Git, Fleet uses the project root when available.
For ordinary directories it uses the working directory, and Dashboard shows
`No Project`.
Moving the primary project directory gives future launches a new Space ID.
Lisp callers can choose an existing Space with
`:labels '(:herdr.space "SPACE_ID")` to retain their own naming policy.

The app can open after the agent starts. While Fleet is connected with the
option enabled, it fills an empty Space name when the app adopts the terminal.
An explicit Space name survives later launches. The app enables Core keep
when adopting a terminal. Closing its pane in Herdr App ends the terminal.
Closing an Emacs attach buffer detaches the viewer.

## Dashboard and commands

Run `M-x agent-fleet` or use `s-d` with the binding above.

For a direct jump, run `M-x consult-agent-fleet`, type part of a worktree
name, subdirectory, agent type or task title, and press `RET` to attach.
Each candidate shows the terminal ID, Project, location, agent type and reported
work status. For agents in the same directory, the final field shows the
reported title, falling back to the status message or terminal title when
available.

```text
[t7]  ·  api › ./frontend/  ·  codex / working  ·  Fix login timeout
[t9]  ·  api › worktree auth-fix › ./backend/  ·  codex / idle  ·  Audit refresh tokens
```

Dashboard and review bindings take precedence over Evil's defaults in these
views. Explicit user bindings can still override them. Use the arrow keys or
`C-n`/`C-p` to move between rows. Dashboard actions work directly and in the
`h` Transient menu. Prompt buffers have local submit, attach and return keys.

The table shows Agent, Type, Status and ID. The name column uses up to the space
available in the window, expanding for long names and shrinking in narrow views.
Truncated names have an ellipsis; hover for the full text or open Details (`I`).
Status pairs short markers with theme colors. Bold `! blocked` and `× error`
stand out beside `▶ working`, `✓ done` and muted `○ idle`. Agents without a
work report show `unreported`. In history, `× finished (1)`, for example,
highlights a nonzero process exit.
Type retains room for names such as `claude-code`. Role and parent information
are in Details; a member with a parent also has a muted relationship annotation.
Projects appear once as emphasized group headings with visible member counts
and a muted canonical root path (`~` abbreviates the local home directory).
The header shows column titles; the mode line shows connection health,
visible/total counts and active filters. Project filter labels are shortened;
their full identity remains in heading tooltips, the mode-line tooltip and Details. Empty lists explain
how to start an agent or adjust filters. When a selected record disappears,
selection moves to a remaining row instead of an empty line.

Use the left and right arrows to cycle through the status filters above the
column titles, wrapping between All and Idle. You can also click a filter or
press its number. Both arrows and numbers work in the Dashboard and its `h`
menu. A star marks the active filter.

![Dashboard filtered to three working agents across two projects, with the h menu showing available commands](docs/images/dashboard-commands.png)

Counts follow the current Project, Fleet membership (`A`) and history (`H`)
settings. They update as Core reports changes, even while another status is
selected. `1` clears only the status filter. Keys `2` through `5` match the work
status shown on live agents. Use `3` for agents that report `done` and are
still running. Finished records, recovering terminals and agents with other
statuses, including `error`, appear under All. Narrow windows drop counts first,
then shorten labels. Hover over a button for its full label and count.

| Dashboard key or `h` menu suffix | Action |
|---|---|
| a / RET | Attach |
| r | Focus or open the agent in [Rex](#open-an-agent-in-rex) |
| v | Observe live without sending input or resizing the agent PTY |
| N | Start an agent through minibuffer prompts |
| J | Start for the current Project |
| s | Compose a blank prompt |
| P | Compose with code from the buffer that opened Dashboard |
| o | Read an output snapshot |
| I | Identity, state and parent details |
| R | Rename the agent's Fleet display name |
| m / d | Magit status / working-tree diff |
| i / x | Interrupt / explicitly end a program |
| c | Review finished-history cleanup |
| F / + | Send a file / adopt an agent |

All action keys in the table work directly in Dashboard, including `I` for
Details and `N` for a new agent. Dashboard also binds `h` (menu), `n/p`, `j/k`, up/down arrows and
`C-n/C-p` (agent navigation), `g` (refresh), and `q/C-g/Escape` (return).
Within the menu, `n/p` also navigate and keep the menu open. Only explicit
navigation updates the pinned menu target; background events cannot redirect
an action. Use `/` for the Project filter and `H` for history.

Press `C-s` in Dashboard or its `h` menu to find an agent in the current
view. Search by name, terminal ID, type, Project name or working directory.
The minibuffer includes full names and IDs even in narrow windows. Press
`RET` to select the matching row, then `a` to attach or `o` to read its
output. `C-g` cancels the search. Enable history with `H` to include
finished agents.

Press `A` to show all local Core terminals, including agents launched outside
Fleet and ordinary shells. A leading `+` marks a terminal outside Fleet.
Select its row with `n/p` or `C-s`, then press `+` (**Adopt agent**).
Fleet checks that Core acknowledged the ownership label on the terminal you
selected. If Core reconnects and the ID now belongs to another terminal,
refresh the Dashboard and select the intended row again.
Press `A` again to return to Fleet members. Each time you open Dashboard it
starts with Fleet members only. Each window keeps its own filters and selected
row when returning from Details or another review. Project, status and history
filters apply in both views. In the Fleet-only view, `+` opens the terminal
picker.

Renaming uses a minibuffer prefilled with the current display name; `RET` saves
and `C-g` cancels. Names may contain spaces and Unicode, but cannot be blank or
contain control characters. Core persists the display name as `fleet.name`;
the original Core terminal name, ID and attached session remain unchanged.
Dashboard refreshes from Core events and keeps the renamed agent selected.
Attached and read-only viewer buffer names and mode lines follow the same
display name, including existing viewers after a rename or reconnection.
Fleet viewer names take precedence over Ghostel's program-title naming.
Use `R` or `h R` in Dashboard to rename the selected agent.

Agents are grouped by canonical Project, with disambiguated short headings.
Linked worktrees share one group; absent Projects have a separate
`— No Project` group. The current
Project is placed first when opening from code or an attached agent. Agents
in the main checkout appear directly under the Project heading. Each linked
worktree follows with its own heading and a muted checkout path beside its
name when space permits. Within each checkout, Dashboard lists blocked agents
first, followed by error, done, working and idle. Agents with the same status
are sorted by name. Row highlighting and
navigation always target agents, not headings. The Transient menu pins the
selected agent identity when opened, so later events cannot redirect its actions.

Project headings start at the left margin. Main checkout agents and linked
worktree headings sit one level in, with each worktree's agents one level deeper.
When a window is too narrow to fit agent names alongside Type, Status and ID,
Dashboard hides ID first. Details (`I`) always includes the terminal ID.

The connection banner shows stale/disconnected state independently of program
state. Project identity follows the canonical Git common root across linked
worktrees. Group headings use the project root's directory name; same-name
projects gain enough parent path components to distinguish them. Filtering
continues to use full canonical identity, never the displayed name. Independent
clones and nested repositories remain separate Projects.

Subdirectories get a muted location relative to the agent's checkout, such
as `./frontend/`. Agents at the checkout root need no directory annotation.
Hover over a checkout heading for its full path. Long paths
retain their trailing components with a leading ellipsis; full paths remain
available in tooltips and Details (`I`). A Project heading's path moves to its own line
when little space remains beside the title. `n` / `p` skips annotations and
heading paths, while actions on an agent's annotation still target that agent.

Non-project agents stay together under `— No Project`, with their actual
directory shown beneath each row without a redundant label. Missing or
inaccessible directories get an explicit warning instead of silently looking
like ordinary non-project folders.
No historical project identity is fabricated for them. Routed remote terminals
are excluded from Dashboard, selection and cleanup; direct operations reject them.

Local Project discovery is cached by canonical directory and project backend
for up to 30 seconds, including results with no Project. Events reuse that
discovery rather than running Git for every status change. A directory change
uses a different entry; missing directories invalidate their entry immediately.
`g` in Dashboard or Details forces rediscovery (use it after creating project
markers or changing repository layout). Automatic refreshes rediscover expired
entries on demand; this cache is not lifecycle state. Explicit project launches
always rediscover the current checkout before starting.

The `Type` column shows the program's reported `status.app`, falling back to
the launch executable's name (for example, `claude`, `codex` or `pi`). It is
separate from the agent/helper role shown in Details. Details also shows
whether the type came from a report or the launch command. Unknown types show
an em dash; wrappers remain their literal command name until an app reports.
This fallback never supplies or changes reported work status.

Details (`I` in Dashboard) groups runtime and reported work status, program/location,
relationships and recovery, and labels into readable sections. Each agent has
its own view, pinned to its full identity. `g` refreshes that snapshot while
preserving point; a failed refresh keeps the last successful record visible.
The header always shows current connection health separately from the snapshot.
Use `RET` to attach, `v` to observe, `p` to compose a prompt, `o` for output,
or `m` / `d` for Magit status / diff. These actions use the displayed agent
without another selection prompt and preserve the attached terminal's geometry.

Select code and press `s-d` to open Dashboard. Choose the recipient with
`n` / `p` or `C-s`, then press `P` to compose a prompt for that row.
Each window remembers the file path and selected line range from the moment
Dashboard opened. Selections up to 4000 characters also include the text,
including unsaved edits. Use `s` for a blank draft. Neither action sends text
until you press `C-c C-c`. Use `C-c C-k` to return to Dashboard and `q` to
return to the editor.

To pick an agent directly from code, press `C-c P` or run
`M-x agent-fleet-prompt-dwim`. The minibuffer lists all live Fleet members.
Agents in the current checkout come first, followed by other worktrees of
the same Project, then all remaining agents, including those without a Project.
Search by name, ID, location, type, status or task title. In Fleet views the
command uses the selected or attached agent without another picker.
The draft keeps the source file's full path even when the recipient works
elsewhere. Fleet never saves files automatically. Review unsaved text before
sending with `C-c C-c`.

Prompt buffers use `C-c C-c` to submit once and enter the agent's terminal after
Core acknowledges submission. If that agent already has an interactive viewer
in another window of the same frame, Fleet selects that window and restores
the preceding buffer, point and scrolling. A prompt opened through Dashboard
with source context returns the editing window to the code. Code and terminal
windows keep their layout and terminal dimensions. Hidden viewers use the current
window as before. `C-c C-a` follows the same rule without
sending text; `C-c C-k` returns to the preceding view. Automatic attachment only
happens while the submitting window still shows the prompt and has focus; it
does not interrupt another window, application or active minibuffer. If attaching
fails, the prompt retains its submission result and attachment error. Use
`C-c C-a` to retry attachment without resending. Successful attachment hides the
prompt but retains its text and result in the buffer.

The recipient and a styled result appear above the draft; status text is separate from the
editable prompt and is never sent. Rejections show Core's readable reason,
while the original structured response is retained. Submission requires a valid
Core acknowledgement with a turn number; it does not confirm work completion.
Drafts are retained on every outcome, including immediate transport errors.
Neither a closed buffer nor a local timeout cancels delivery. Unknown outcomes
are never automatically retried.

## Attachment and review

Ghostel runs `hc attach ADDRESS` with the pinned Core endpoint. One live viewer
is reused for each Core/terminal identity. Attachment replaces the origin
window without splitting. Killing its buffer or process detaches the viewer,
preserving the agent.

![Emacs editing retry.py on the left and an attached Pi terminal on the right showing five passing tests in the retry-policy worktree](docs/images/attached-terminal.png)

The viewer is refreshed when displayed again (including in an unselected window),
when its window is selected, when its frame regains focus, on repeated attachment,
or when a visible terminal window changes size (for example, closing a Magit split).
Reloading the attachment module also updates existing viewers' refresh hooks.
Fleet coalesces these requests and uses Ghostel's `ghostel-force-redraw` when
available, retaining its input-method redraw protections. This refresh sends
no keys, reconnects no process and requests no PTY resize. On same-size returns,
point and scrolling are preserved. After an actual size change, Ghostel handles
PTY resizing and placement of the live input viewport; Fleet does not restore
the smaller window's scroll offset over it. History readers and explicit Fleet
return positions remain protected. Live-input detection uses Ghostel's optional
cursor-position helper; older versions without it retain position preservation.
After a geometry change, Fleet coalesces redraws for 250 ms to allow hc's
size sampling and the program's resize output to arrive. Hiding the terminal
discards that display's pending viewport adjustment. Ordinary buffer
arrivals do not shorten this delay. It sends no input and does not poll;
output arriving later still relies on Ghostel's normal rendering.
For reading history, use Ghostel's Emacs or copy mode; terminal input modes
can follow the live cursor again when subsequent program output arrives.
It can recover stale
local rendering, but cannot fix incorrect output produced by the agent itself.

From an attached terminal, prompts (including Send File), output, details,
launch forms, cleanup and Fleet's Magit status and diff reuse the terminal
window. Use `C-c C-k` in a form or `q` in a review to go back one step.
The hidden terminal stays connected at its original size. Resizing its visible
window still reaches the PTY. Third-party window commands may change the layout.

Output is a finite snapshot. `g` refreshes the same pinned agent
without moving focus or resizing its terminal. Failed refreshes preserve the
previous snapshot. Dashboard `v` or `M-x agent-fleet-observe` opens a
realtime `hc attach --observe` viewer. Interactive and observe viewers
are reused separately. In an observer, `q` closes the observer client and returns
to the preceding buffer and position; the agent and any interactive attach
client keep running. Ordinary interactive attach still sends `q` to the program.
Core ignores observer input and resize; explicit Fleet
commands such as Prompt remain available. Its own viewport may crop/wrap output when its size differs
from the agent's PTY; it does not take over the agent's dimensions.

Fleet does not route server requests, manage external-editor frames or configure
`EDITOR` / `VISUAL`. Configure the editor where the agent actually runs; changing
Emacs's environment does not reconfigure an existing Core program. Automatic
focus restoration and editor cancellation follow Emacs and the CLI's behavior.
To compose a new message through Fleet, press `s` in Dashboard.
When upgrading from the editor bridge, remove its require/mode settings and
restart Emacs after finishing active external edits.

Magit opens the agent's actual local checkout. When Fleet recorded a review
base, the diff includes tracked changes since that commit, including commits
made by the agent. Status also lists untracked files.

## Existing worktrees

Manage worktrees and branches through Magit or Git. Fleet does not create or
remove them. Use New agent (`N`) to select an existing worktree directory, or
start from a buffer in that checkout with `agent-fleet-start-for-project`.
Agents in the primary checkout and its linked worktrees share one Project,
including when the repository is a submodule. Each agent retains its actual
working directory for attachment context, path display and Magit review.

```elisp
(agent-fleet-start '("claude") :cwd "/code/worker")
```

Press `d` in Dashboard to review the selected agent's checkout in Magit.
Here the diff and the attached Pi terminal both show `retry-policy`.

![Magit showing the retry-policy diff beside the attached agent's Git status and diff summary for the same worktree](docs/images/worktree-review.png)

## Local file attachments

From an editor buffer, press `C-c F` or run `M-x agent-fleet-send-file` and
choose a live agent. In Dashboard, press `F` to use the selected agent.

Choose a local file of up to 8 MiB. Fleet immediately uploads the saved
contents from disk through `terminal.put`. Once Core confirms the upload,
Fleet opens a draft with the attachment path. Add your instructions and press
`C-c C-c` to send the prompt. Closing the draft leaves the attachment in Core
until the terminal's history is removed. The checkout stays unchanged.

Fleet supports local terminals only. Remote creation, machine management,
remote Project mapping and remote code review are not supported. Use Core's
own tools for remote sessions. **Adopt agent** lists only local Core terminals.

## End programs and clean history

Interrupt asks the program to stop its current work. Kill explicitly ends its
program and previews dependent descendants. Core may also end descendants
created after that preview; Fleet cannot atomically freeze this relationship.
End, interrupt and wait show concise results with the agent name and address.
An interrupt that leaves the agent working, a wait timeout and an unknown
outcome are reported explicitly; none is presented as successful completion.
Responses are never retried automatically. `M-x agent-fleet-control-results`
opens the latest 30 outcomes in this Emacs session, retaining pinned identities,
original responses and structured diagnostics without interrupting navigation.

Cleanup has one meaning: remove finished Fleet terminal records and their
retained output history. It never kills programs and never deletes directories.

```text
agent-fleet-cleanup
  -> review all eligible finished Fleet records on this connection
  -> SPC to exclude individual records
  -> C-c C-c to execute once
  -> results in the same buffer
```

The review starts on the first record. Use `n` / `p` to move between records;
selection changes keep the current record in focus. Records are grouped by their
reported directory, with aligned agent names and terminal IDs. Directory groups
only affect presentation; removal still processes children before parents.
The review shows the selected count and checkboxes. Results replace checkboxes
with outcome labels and show only nonzero outcome counts, including unattempted
records. Success, skipped and error outcomes use theme-aware faces; diagnostic
text remains visible beneath the affected record.

Dashboard filters do not restrict cleanup. Live agents, including those reporting
done, are preserved. Records with remaining children are retained so relationships
are not lost. Finished children are processed before parents. New records created
after review are not added to the selection.

Identity, current state and Fleet association are rechecked before each removal.
Core also rejects removal of live terminals. Failed/uncertain results and
unattempted targets remain visible; uncertain outcomes stop further removals.
Each result retains its reason and structured error, including the original
response when a removal acknowledgement does not match the reviewed target.
There is no automatic retry and no worktree cleanup.

## Verification

- `make test`: strict byte compilation and isolated ERT, including terminal-key
  dispatch, lifecycle safety and presentation regressions.
- `make test-live`: fresh temporary Core session/config/state; validates events,
  reconnect, history removal, parent/child termination and local file attachments.
  With `rex` installed it also tests Project grouping, worktree directories,
  viewer reuse after splits and renames, input and detachment on an isolated Rex server.
  Set `FLEET_TEST_HC`
  when hc is outside PATH.
- `make test-optional OPTIONAL_LOAD_PATH='-L /path/to/evil -L /path/to/goto-chg'`:
  separate integration checks for actual Evil keymaps and widget fields.
- `make test-gui GUI_LOAD_PATH='-L /path/to/ghostel/lisp -L /path/to/compat ...'`:
  a fresh graphical Emacs with Ghostel and any optional integrations on its
  load path. Tests real Ghostel attachment, same-window navigation, geometry
  and detach, plus Magit when available. With Evil installed, it also checks
  Dashboard and form commands with Evil active. Results go to `FLEET_GUI_RESULT`
  or `/tmp/fleet-gui-result`.

See [the protocol contract](docs/PROTOCOL.md) and
[the pinned schema](docs/hc-0.1.17.openrpc.json).
