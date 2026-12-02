# rex-extensions

Extensions for [Rex](https://www.superlogical.com), the terminal multiplexer.
Each extension is a directory with an `init.lua` that Rex's configuration
file loads.

## Extensions

### unread-tabs

`Go to Unread Tab…` — shows every tab whose programs reported a status that
needs attention (blocked, error, or done, reported through OSC 7501), lets
you search the list, and switches to the tab you pick, across sessions.

- **Action:** `unread_tabs` (also in the command palette)
- **Keybind:** `alt+cmd+j`

```sh
rex do unread_tabs                  # blocked, error, done (default)
rex do unread_tabs working=true     # … plus tabs that are still working
rex do unread_tabs idle=true        # … plus idle programs
rex do unread_tabs minutes=30       # only statuses from the last 30 minutes
```

#### How it works

The action walks every session on the server, asks each terminal for its
`program_status` records, and builds one entry per tab that holds a record
in an attention-worthy state. The tab you are looking at is skipped.

How the list is shown depends on the server:

- **Newer servers** (with `rex.ui.pick`): the list appears in the command
  palette; type to filter, Return to jump.
- **Older servers**: a floating terminal opens with an
  [fzf](https://github.com/junegunn/fzf) picker (a numbered menu when fzf
  is missing). The layer closes by itself when you pick or cancel.

After a choice, the window is made active on the server
(`session.focus_window`) and the app that ran the action is asked to show
the session and window (`session.select`).

#### Caveats

- "Unread" is approximated from program status records the server still
  holds; Rex tracks per-app "seen" state privately, which the server API
  does not expose. A status you already looked at stays listed until the
  program reports a new one. Use `minutes=` to narrow the window.
- The fzf fallback runs on the machine hosting the Rex server, so `fzf`
  (optional), `jq`, and `rex` must be reachable there.

## Installing

Load an extension from `~/.config/rex/init.lua`:

```lua
dofile(os.getenv("HOME") .. "/dev/rex-extensions/unread-tabs/init.lua")
```

Then reload:

```sh
rex config reload
```
