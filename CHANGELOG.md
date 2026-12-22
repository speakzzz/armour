# Changelog — speakz-armour

All notable changes on the `speakz-armour` branch. Several are security fixes;
see the **Security** headings and upgrade promptly.

Every change ships with a `tcltest` suite under `tests/` (run `./tests/run.sh`).
The suites load the real procedures out of `armour.tcl`, so they fail if the
code regresses. 453 tests across 37 suites at time of writing.

Releases are listed newest first.

---

## Unreleased

Five faults in the channel-scan machinery, the last-host list that
`add black last` depends on, an `exempt` command that exempted nobody, and seven
procedures that were quietly using a namespace array as a local.

### Fixed

- **Seven procedures were using a namespace array as a local, silently.** Tcl
  resolves an unqualified variable name inside a procedure to a *local*
  variable, so a procedure that touches a namespace array without
  `variable <name>` gets a fresh, empty local: every write is discarded when the
  procedure returns, every read finds nothing, and there is no error or warning
  either way.

  | procedure | array | effect |
  |---|---|---|
  | `arm:cmd:rem` | `data:lasthosts` | `rem <chan> last N` could never work — always "error: no hosts in memory" |
  | `mode:rem:d` | `chan:mode` | `info exists` always false, so the procedure always returned early |
  | `flud:lock` | `chan:mode` | the lock's `"secure"` write was discarded |
  | `raw:join` | `nick:uhost` | the host was never recorded on join |
  | `raw:nicknoton` | `nick:uhost` | could not see what `who` had stored |
  | `check:floodnet` | `nick:host` | `nick:host` has no other writer, so it was never populated at all |
  | `captcha:web:check` | `data:kicknicks` | the same block five other procedures get right, so `paranoid:klimit` never counted on this path |

  The class stayed hidden because `get:val` performs its own `variable $var`
  internally, so the `get:val` reads sitting beside the broken ones worked
  perfectly. Only the direct `info exists`, `set` and `incr` forms fail.

- **`add` and `rem` could not find last-host data for a mixed-case channel.**
  The three command-side `data:lasthosts` reads used `$chan` while `raw:join`
  writes `$lchan`, and a direct `info exists` is case sensitive — unlike
  `get:val`, whose lookup is a case-insensitive regexp. Same shape as the
  `nick:override` fault above.

- **`exempt` did not exempt anyone from the join scan — its entire documented
  purpose.** `help/exempt.help` describes it as adding "a temporary exemption for
  given nick, to allow them to join the channel without being scanned".
  `arm:cmd:exempt` stored the override keyed by the nickname alone, while the
  variable's own comment says `(by chan,nick)` at all four of its declarations,
  and three of the four readers looked it up that way:

  ```
  raw:join            nick:override($lchan,$snick)    <- never matched
  raw:join (clear)    nick:override($lchan,$snick)    <- never matched
  pubm:scan:process   nick:override($lchan,$nick)     <- never matched
  pubm:process        nick:override($nick)            <- matched
  ```

  An exempted client joined, was scanned, and could be kickbanned anyway. Only
  the channel-text entry point honoured the exemption, which is why the command
  was not obviously broken: text flooding was exempted, joining was not.

  The case of the nickname mattered too. The other nick-keyed arrays in
  `raw:join` use `$snick`, the un-lowercased `[split $nick]`, but are read
  through `get:val`, whose lookup is a case-insensitive regexp. `nick:override`
  is read with a direct `[info exists]`, which is case sensitive, so the writer's
  `[string tolower]` had to be matched by the readers. All five sites now use
  `$lchan,$lnick`, and the expiry timer unsets the key the writer created.

- `help/exempt.help` ended with a stray double quote.

- **`add <chan> black last <N>` was usually working from a near-empty list.**
  `data:lasthosts` was wiped every time it filled: the trim read
  `[get:val lasthosts $lchan]` while every other line in the block reads
  `data:lasthosts`, so `get:val` found no such array, returned `""`, and
  `lreplace "" N N` is `""` — replacing the whole list with nothing. With
  `cfg(lasthosts) 5` the list sawtoothed 1,2,3,4,5,0,1,2…, so the command would
  act on two or three hosts, or report none in memory at all. That is the command
  you reach for mid-floodnet, which is the worst moment for it to be two-thirds
  empty.

  Correcting the array name alone was not enough. `$pos` was the configured limit
  minus one, but the list had just been extended by one, so the element to drop
  sits at `end`. As written it kept the very first host forever and dropped the
  second-oldest in its place: `h9 h8 h7 h6 h1` rather than `h9 h8 h7 h6 h5`.

- **`chanscan` did nothing while a channel's mode was `off`.** `who` returned
  early on that mode, and a manual chanscan sends its own `/WHO` whose replies
  arrive at the same handler — so the scan was issued and reported but every
  reply discarded before matching, while `mod.help` advertised that manual scans
  still worked. The guard now yields when a scan is in progress and still skips
  ordinary joins. Resolves the `TODO: don't halt if chanscan in progress` that
  sat on that line.

- **Every chanscan reported "scanned 0 users".** The per-user counter was
  incremented as `scan:full(count,$lchan)` while both its initialiser and its
  reader use `scan:full($lchan,count)`, so the figure reported at the end was
  always the initial zero — and the stray key survived the `$lchan,*` cleanup
  glob, leaving one per channel behind for the life of the process.

- **A channel with an uppercase letter in its name never registered as a full
  scan.** `scan:full` is written with the lowercased channel but was read with
  the channel as the server gave it, at both `who` and `raw:endofwho`.

### Upgrade notes

- `chanscan` on a channel whose mode is `off` now actually scans. If you have
  been running it on `off` channels and seeing no bans, expect it to act this
  time.

---

Four settings in `armour.conf.sample` were declared and never read, so setting
them did nothing. All four are now implemented; none needed removing, and in
three cases the hook the setting wanted was already in the code.

### Fixed

- **`cfg(adapt)` did not switch adaptive floodnet detection off.** Nothing read
  it, while `adapt:types:join`, `adapt:types:who` and `adapt:rate` all were — so
  detection was effectively always on and `cfg(adapt) 0` had no effect at all.
  `check:floodnet` already gated its adaptive half on `$doadaptive`, which was
  set from the ident test alone, so the switch is a widening of that one
  condition. Gating the whole procedure would have been wrong: it also handles
  the manual `joins:secs:hold` entries, which have nothing to do with adaptive
  detection and must keep working when it is off.

- **`cfg(lockegg:flag)` did not choose the flag for the locked-down eggdrop
  commands.** The lockegg block is 140 `unbind` statements followed by 122
  `bind` statements, and every one of the re-binds was a hardcoded `n|-` —
  owner only, whatever the setting said. The re-binds now use a variable built
  from the setting, so the egg can be locked to masters rather than owner. The
  unbinds are deliberately untouched: an `unbind` only matches the flags eggdrop
  bound the command with, and those differ per command, so flattening them to
  one flag would silently stop unbinding most of them.

- **`cfg(country:ident)` did not control country scans.** Blacklist entries of
  type `country` now run only for a client with an unresolved ident unless the
  setting is on; whitelist entries always run, as the sample documents. The
  existing `$ipscan` condition is unchanged.

- **`cfg(text:newcomer)` was not a default for anything.** It now defaults the
  per-entry `onlynew` flag across a channel's text entries, at the two
  `pubm:scan` sites. The two `scan:match` join-path sites keep the per-entry
  test, since the setting is scoped to text matching by both its name and its
  position in the config. The per-entry flag was already fully implemented; only
  the channel-wide default was missing.

- **A command that threw told nobody.** `coroexec` created the coroutine with no
  error handling, so an error anywhere in a command handler left the user with no
  reply whatsoever and only a raw Tcl error in the log. This is how `country`
  came to be broken on every single use without anyone noticing, and 48 handlers
  can still be made to throw by an unmatched `{` at the start of a word, because
  they parse their argument with `[lindex $arg N]` — a Tcl *list* operation on
  raw user text — rather than `arg:word`. Handlers now run through `coro:wrap`,
  which catches, logs the failing handler at `debug 0` and its arguments at
  `debug 2`. `yield` works inside the catch, so a handler that suspends and
  resumes is unaffected.

### Upgrade notes

- `cfg(adapt) 0` genuinely disables adaptive detection now, which it never did
  before. The sample default is `1`, so nothing changes unless you had set it
  to `0` and believed it was taking effect.
- `cfg(lockegg:flag)` takes effect at load, not on `rehash`, since the binds are
  created when the script is sourced — use `.restart`. If you set it to anything
  other than `n`, check the result with `.binds dcc`: a flag mask eggdrop does
  not recognise would bind nothing, silently.
- `cfg(country:ident)` defaults to `0`, which now means blacklist `country`
  entries stop matching clients with a resolved ident. If you rely on country
  bans applying to everyone, set it to `1`.

---

## Release — revision 2026122201

Command arguments reached the command procedures as Tcl lists rather than as
text. A list renders with list quoting, so any argument beginning with `#` came
back brace-wrapped — breaking the optional channel argument on three of the five
ways a command can be invoked.

### Fixed

- **Every `?chan?` argument was broken over `/msg`, the `c <cmd>` prefix form,
  and the nickname and `*` prefixes.** Five dispatch sites passed the argument
  on as a Tcl list: `userdb:pub:cmd` (`set a [lrange [split $a] 1 end]`), the
  per-command `msg` dispatcher (`[split $a]`), and four sites in
  `arm:pubm:binds` (`[lrange [split $text] N end]`). `#` is special at the start
  of a list element, so `#netherlands` arrived as `{#netherlands}`. Commands that
  read their argument as text through `arg:word` saw the braces, the `ischan`
  branch never fired, and the channel was consumed as the next positional
  argument:

  ```
  c mod #netherlands 383 onlynew on
  (error): no such entry exists (id: {#netherlands})
  ```

  Commands reading their argument with `[lindex $arg N]` — `add` among them —
  were unaffected, because list indexing unwraps the very quoting the dispatcher
  added. That is why some channel arguments worked and others did not, depending
  on the command and the prefix form used. The glued-prefix form (`cmod #chan`)
  and DCC always passed the argument through untouched and were never affected.
  All five sites now pass text via `arg:tail`; `arm:pubm:binds` keeps the line
  verbatim in `otext`, since it reassigns `text` to a list before those
  dispatches run.

- **A text blacklist entry could not hold a phrase.** `add` reads its value as
  one whitespace-free word, so everything after the first chunk became the
  reason — which is a structural problem for the one match type whose purpose is
  matching phrases. A double-quoted value is now pulled out before parsing, as
  the `-unban` flag already was, and the extraction deliberately precedes the
  `-unban` block because that block re-joins the argument on whitespace. The
  command log records the line as typed.

- **A pattern value became one entry per word.** `arm:cmd:add` set its iteration
  variable with `set loop $value` for the `regex`, `rname` and `text` methods,
  then ran `foreach tvalue $loop`. Tcl parses a bare string as a list, so a value
  containing whitespace was iterated word by word:

  ```
  c add #chan black text "reach me on" ban spam
  added text blacklist entry (id: 387 -- value: reach ...)
  added text blacklist entry (id: 388 -- value: me ...)
  added text blacklist entry (id: 389 -- value: on ...)
  ```

  Latent for as long as every value was a single word, which iterates once and
  hides the fault; quoting made it reachable. `[list $value]` makes the intent
  explicit. The comma-separated form for the other methods is unchanged.

- **Every upgrade that introduced a config setting raised a false alarm.**
  `update:config` read each setting with `cfg:get` *before* testing
  `[info exists cfg($var)]`, and `cfg:get` announces
  `(!CONFIG ERROR!) -- setting not found` to the report channel for a setting it
  cannot find. So a genuinely new setting produced a config error on the line
  immediately before the code that handled it correctly:

  ```
  info: check 1 new config setting (weather:geo:key)
  Armour: config error -- setting not found: cfg(weather:geo:key)
  ```

  The setting was written to the rebuilt config regardless; the notice was pure
  noise. The lookup now happens only for a setting that exists.

- **Five unguarded `putlog` calls in `check:floodnet`**, which runs on every
  join, once per adapt type — a steady stream into the partyline and the log on
  any busy channel. Converted to `debug 4`, matching the lines around them.

- `help/mod.help` omitted `onlynew`, `continue` and `ircbl` from its usage line,
  so `help mod` could not tell you the newcomer restriction exists, and
  misspelled `onlykick` as `onolykick`. `help/add.help` excluded `text` entries
  from `?joins:secs:hold?`, which the gate at `armour.tcl:7148` allows — its own
  error message reads "host, regex, and text blacklist types".

### Upgrade notes

- The two help-file edits ship as `apply-help-39.py` rather than inside the
  patch, because help-file line endings vary between checkouts and `patch`
  refuses a hunk whose endings differ from the target. The script replaces at
  byte level and leaves each file's endings exactly as it found them; it refuses
  as a whole if any target line is missing, and is safe to re-run.
- `filecount` in `.version` is unchanged — the new suites live under `tests/`,
  which is not tracked.
- A text blacklist value containing spaces must be quoted:
  `add #chan black text "reach me on" ban spam`. Unquoted values behave exactly
  as before.
- After upgrading, confirm with `c mod #chan <id> onlynew on` and
  `c add #chan black text "reach me on" ban spam` — the first should no longer
  report `no such entry exists`, and the second should create one entry.

---

## Release — revision 2026122200

Further static checks: `cfg:get` names against the settings actually defined,
procedure call sites against their signatures, `bind` targets against defined
procedures, registered commands against the help files, and HTTP call sites for
guards, timeouts and token release.

### Fixed

- **Three HTTP calls were never guarded, despite appearing to be.** The timezone
  lookups in `moduser`, `set` and `time` were written
  `if {[catch "set tok [http::geturl …]" error]}` with a *double-quoted* catch
  script. Tcl substitutes `[...]` inside `"..."` while evaluating `catch`'s own
  arguments, so `http::geturl` ran before `catch` was invoked and the error
  escaped uncaught. Each also had no timeout, and each error branch called
  `http::cleanup` on a `$tok` that may never have been assigned — the same fault
  fixed at ten other sites in revision 2026092600, which this form hid from that
  pass. All three are now braced, timed, and clean up only a token that exists.
  No other quoted `catch` in the tree contains a substitution.

- **Fourteen synchronous HTTP calls had no timeout.** eggdrop is
  single-threaded, so one of these blocks the whole bot — every channel, every
  command — until the OS abandons the connection. Tcl's default is `-timeout 0`,
  meaning wait forever, and nothing sets a global default: `http::config` is only
  ever called with `-useragent`. 18 of the 32 call sites already passed
  `-timeout`, so these were stragglers rather than a decision. `weathergov` was
  the worst case, with four chained requests in one command.

- **`packages/libdronebl.tcl` never called `http::cleanup`** — two `geturl`
  calls, zero cleanups — so every DroneBL submit and lookup leaked the token and
  its socket for the life of the process. `talk` now also reports a request that
  did not complete rather than returning an empty body its caller would surface
  as "unknown response", and `classes` stops reading the response body a second
  time after unregistering the handler.

- `plugins/push.tcl` was missing `set tok ""` before its guarded `geturl` — one
  line of the 2026092600 HTTP fixes that never reached the repository, which
  `tests/http.test` had been failing on.

- `help/rem.help` had mixed CRLF and bare LF endings, left from a fuzzed hunk.
  Normalised to CRLF, matching `help/add.help`.

- **`eggdrop.conf.sample` made every formatted timestamp wrong.** It built
  `set env(TZ) "$timezone$offset"` from `timezone "UTC"` and `offset "+5"`, and
  `env(TZ)` is what Tcl's `clock format` reads — so it decides the times Armour
  prints in `showlog`, `note`, and anywhere else it formats a stored timestamp.
  POSIX TZ offsets are inverted from the intuitive reading: `UTC+5` means five
  hours *west* of UTC, so 17:14 UTC formatted as 12:14. A fixed numeric offset
  also carries no daylight-saving rule, so for half the year everything is an
  hour out — which is why `showlog` could report 12:14 for a command run at
  13:14. The sample now sets `offset "0"` and `env(TZ) "UTC"` so the three
  settings agree, with a comment explaining the sign inversion and naming IANA
  zones to use instead. **Your own eggdrop conf needs the same change by hand.**

- **`install.sh`:** `ARMOUR_LAODED` was a typo for `ARMOUR_LOADED`, so
  `add_bot`'s reset never applied and the "is Armour loaded" state could go
  stale; `deploy_from_file` took `$@` unquoted, re-splitting any path containing
  a space; nine bare `cd` calls could leave the script running in the wrong
  directory after a failure, with later steps writing there; `ask_yes` used
  `return true`, which bash rejects with "numeric argument required" and a
  return of 2, so both branches reported failure (no callers today, so latent);
  and a local `extra` was set and never read. shellcheck now reports nothing at
  warning level.

- `deploy`'s `armSettings` includes `web`, which neither `.ini` sample
  documented, so `deploy` wrote a `web=` line nothing described.

- `randfile` was defined unguarded in both `openai.tcl` and `summarise.tcl`, so
  whichever plugin loaded second silently replaced the other's copy. Harmless,
  since the bodies are equivalent, but `ask:jsonesc` beside it is guarded and
  this now matches. Every duplicate definition in the tree now has at most one
  unguarded copy.

- `update:config`'s summary printed the wrong variables on two lines: one tested
  `$existrblcount` and printed `$new`, the other labelled a new count with
  `$existrbltext`.

- **`mode:rem:b` looked up global access on the wrong channel.** It read
  `db:get level levels uid $uid cid 0`, while all eleven other global-level
  lookups in the file use `cid 1`. `cid 0` is not a channel, so the query
  matched no row and `$globlevel` came back empty — and `expr {"" < 500}` is 1
  in Tcl, not an error — so the guard below always took `continue`. The effect:
  when a ban placed by a **global** (`*`) blacklist entry was lifted, the
  automatic removal of that entry never happened. Failed closed and silently,
  so `(auto)` global entries accumulated.

- **`note` read the level for an arbitrary channel.** `arm:cmd:note` passed its
  cid filter as a single equals-joined word, which lands in `db:get`'s `source2`
  with `value2` empty — and `db:get` adds its `AND` clause only when both are
  set. The clause was dropped, so the query returned the level from whichever
  `levels` row SQLite handed back first, for any channel. That value gates
  `note:glob` in three places.

- **Two binds named procedures that do not exist.** `bind msg - whois
  arm::userdb:msg:whois` had no such proc — the five real `userdb:msg:*`
  handlers all exist, this one never did — so `/msg <bot> whois` raised
  `invalid command name` until `binds:sweep` unbound it, then did nothing at
  all. `whois` is an alias of `info` and `userdb:cmd:whois` already exists for
  exactly that, so the dead bind is gone and `whois` is registered alongside
  `info`, reaching the same handler through the normal dispatcher.
  `help/whois.help` had been describing a command that could not run.
  `bind ctcp - TIME arm::ctcp:time` was the same: the block above it unbinds
  eggdrop's own CTCP TIME handler and the comment says "rebind VERSION & TIME",
  but only `ctcp:version` was ever written. `ctcp:time` is now implemented,
  mirroring `ctcp:version`.

- **`ctcp:version` was defined twice.** The copy at line 10393 only logged and
  notified; the one further down actually answers the client, and being later in
  the file it replaced the first at load. So the first was dead — and the worse
  of the two — but two definitions of one procedure is a trap the moment the
  file is reordered. Removed.

- **`userdb:userchan` was dead code that could never have run.** No callers
  anywhere; `userdb:get:chan` (39 callers) is the live "which channel did they
  mean?". In 25 lines it had three faults: its formal parameter was written
  `{$user}`, with a literal dollar sign, so the body read an undefined variable;
  it selected `cid,level FROM channels`, where none of `cid`, `level` or `uid`
  exist (they are in `levels`) and `db:query` does not catch the resulting
  "no such column" error; and one `return` path skipped `db:close`. Removed
  rather than fixed, since nothing wants it.

- **The `weather` command could never load.** Its plugin-dependency guard read
  `if {[info commands arm:cmd:weather] eq ""}`, and `arm:cmd:weather` exists
  nowhere — `plugins/weather.tcl` defines `weather:cmd:weather` and registers it
  under prefix `weather`. The guard was therefore always true and
  `addcmd(weather)` was unset on every start, plugin loaded or not, while
  `addcmd(w)` — registered beside it — was left alone. That asymmetry is the
  tell: `w` has been working and `weather` has not, for the same handler. Same
  family as the dependency-block ordering bug in revision 2026092600; this one
  survived that fix because it tests a name nothing defines. The sample config
  also declared the entry under prefix `arm`, which the plugin overrode at load.

- **`cfg(weather:key)` was two different API keys sharing one name.** The sample
  declared it twice, thirteen lines apart — once for openweathermap.org, once
  for opencagedata.com — and the second won. The two plugins read it as
  different things: `weather.tcl` wants an OpenWeatherMap key for forecasts,
  `weathergov.tcl` wants an OpenCage key to geocode a place name. With both
  loaded, whichever key you set, the other plugin received a key for a service
  it was not talking to and failed with an authentication error from the far end
  rather than anything pointing at the config. The geocoding key is now
  `cfg(weather:geo:key)`; `conf:sensitive`'s `*:key` suffix rule already covers
  it, so `conf` will not echo it to a channel.

- **`report`'s fallback guard tested a qualified name from inside its own
  namespace.** `if {[info commands "arm::report"] eq ""}` runs inside
  `namespace eval arm`, so it resolves against `::arm` — `::arm::arm::report` —
  which never exists. The guard always fired and the fallback was always
  defined, harmless only because the real `report` later in the file replaced
  it. `debug`'s guard four lines above tests the unqualified name correctly.

- **Thirteen output lines left IRC bold open**, carrying an odd number of
  `\002` so the bold ran to the end of the line. Four are user-facing replies —
  `register`, `adduser` (twice) and `deluser` — where the "(uid: N)" suffix was
  written `\002(\002uid:\002 $userid\002)\002`. They now use the form the rest
  of the file uses: plain parentheses, bold label. The other nine are `debug`
  lines in `update:config`, `update:install` and the WHO handler.

### Added

- Help files for the five registered commands that had none: `captcha`,
  `chanlist`, `help`, `reload` and `time`.

### Upgrade notes

- `whois` needs adding to your own config to become available —
  `set addcmd(whois) {  userdb    1          pub msg dcc  }` — since the patch
  only updates `armour.conf.sample`.
- `filecount` in `.version` must go from 134 to 139 for the five new help
  files, or `update install` fetches a partial tree on other bots.
- Global blacklist entries now really are removed when their ban is lifted.
  Expect `(auto)` global entries to stop accumulating.
- **If you use the weathergov plugin, move your OpenCage key to the new
  setting**: `conf weather:geo:key <key>`, and set `cfg(weather:key)` to your
  openweathermap.org key. Until then weathergov reports its key as unset.
- `weather` starts working after a rehash; it has never worked before.


---

## Release — revision 2026102802

A static pass over `armour.tcl` — variables read in a procedure that nothing in
it binds, and assignments whose value is never read — turned up five more faults
of the same kind as the `view dronebl` crash fixed in the previous revision.

### Fixed

- **`country <ip>` threw on every use.** `arm:cmd:country` is the only command
  procedure in the file that never does
  `lassign [db:get id,user users curnick $nick] uid user`, yet it ends with
  `log:cmdlog BOT * 1 $user $uid ...`. The geo answer was sent, then the command
  died with `can't read "user": no such variable` and was never logged.

- **The bot-to-bot scan relay could not work in either direction.**
  `bot:send:dnsbl` parsed the request in the wrong field order: the scanner
  sends `scan:dnsbl <ip> <host> <nick> <ident> <host> <chan>` and the procedure
  did `lassign $text nick ident host ip chan`, so `$ip` held the ident — and was
  then handed to `rbl:score` — while the real channel was dropped.
  `bot:recv:port` lassigned a second `host` between `ip` and `chan`, so `$chan`
  became the first open port number, and the port list then started on the
  channel. `bot:recv:dnsbl` read `$nuh` and `$target`, neither of which it sets,
  had an ident mask missing its `@`, and ended a guard in `returnl`, which is
  not a command. These are `bind bot` handlers for distributed scanning, inert
  unless bots relay scans to each other, which is presumably why it went
  unnoticed. The wire format is unchanged, so bots on older code stay
  compatible — they were producing nothing useful either way.

- **`data:idban` was never written.** `kickban` declares `variable data:idban`
  and then writes `set idban($chan,$id) $mask` — a local array, discarded on
  return. `arm:cmd:rem` tests `info exists data:idban($chan,$id)`, which was
  therefore always false, so removing a whitelist entry never lifted the ban
  that entry had placed. The key is now also unset once the entry is gone, so
  the array cannot grow without bound.

- **`add:conflicts` ignored the channel it was given** (introduced in revision
  2026102800). It read the entry's channel into a variable and never compared
  it, so the "overlaps existing …" note listed matching entries from every
  channel the bot knows, with no indication of which. It now reports an entry
  only when that entry can act on the target channel — same channel, a global
  (`*`) entry, or any channel when the new entry is itself global — and names
  the channel in the note.

- Two dead-value cleanups with no behaviour change: `arm:cmd:mod` fetched
  `limit`, `action`, `hits`, `depends` and `reason` out of the entries dict and
  read none of them, and set `reason` from the entry's reason before immediately
  replacing it with the entry's `depends`; `arm:cmd:showlog` set a `flag_max`
  that nothing read (`-max` works through `$max`, unaffected). The remaining
  ~100 never-read assignments are left alone.

### Upgrade notes

- `rem <id>` on a whitelist entry now really does lift the ban that entry
  placed, which it has never done before. If you relied on the ban surviving
  the entry's removal, it no longer will.
- The `add` overlap note is quieter and names the channel each overlapping
  entry is on.

---

## Release — revision 2026102800

### Added

- **`add dronebl` takes the submission class.** It always submitted with
  `cfg(dronebl:type)`, and nothing typed on the command line could change it:
  the class was read from the config at submit time, and everything after the
  value became the comment — which DroneBL submissions then discarded unused.
  So `add dronebl ip 1.2.3.4 19` submitted as type 17 and dropped the 19
  silently. `rem` and `view` already accepted an optional trailing class, and
  `::dronebl::submit` already honours a leading integer, so `add` was the only
  one of the three throwing the capability away. The syntax is now

      add ?chan? <dronebl|ircbl> <host|ip|last> <value1,value2..> [type] [comment]

  A number in that position is the class for that submission only; anything
  else is the comment, as before, so existing commands keep working. The
  success reply names the class it used. Resolution is one shared proc,
  `rbl:type`, rather than three inline copies of the same fallback.

  Per-channel classes remain impossible: `cfg:get` ignores its `$chan` argument
  for everything except `chan:method`, so `cfg(dronebl:type)` is one global
  value. To change the default permanently, `conf dronebl:type <n>` — which
  writes to the config file and so survives a restart.

- `help/add.help`, `help/rem.help` and `help/view.help` documented none of the
  DroneBL/IRCBL forms. They do now.

### Security

- **`add dronebl` did not read its own access gate.** `candronebl` and
  `canircbl` are computed from `cfg(dronebl:lvl)` / `cfg(ircbl:lvl)` and then
  were never consulted in the RBL branch, so any user allowed to run `add`
  could submit with the bot's DroneBL RPC key regardless of level. The config
  warns that "you are responsible for DroneBL submissions with this key —
  allocate access with care". The level is now enforced, and access to one list
  is not access to the other.

### Fixed

- **`view dronebl <ip>` could never work.** It tested `$value` and `$method`,
  which `arm:cmd:view` never sets, so every invocation threw
  `can't read "value": no such variable` on a live bot. Had that read not
  thrown, the guard below it tested `$method` against `"ip"`/`"host"` — a
  method argument `view` has no syntax for — so the loop would have rejected
  every address anyway. It also hardcoded `[lindex $arg 1]` as the address, so
  `view #chan dronebl <ip>` looked up the word "dronebl". The branch now reads
  its address and class from the argument positions it actually has.

- **`rem`'s DroneBL guard never fired.** The no-access branch set `norbl`,
  while the check below reads `nodronebl`, which stayed 0 — so with libdronebl
  absent the command fell through and called `::dronebl::lookup` on a namespace
  that does not exist. Same mistake as the `canircrbl` typo in `add`, which
  left `canircbl` at 0 and the usage text wrong. Both fixed, plus a guard so
  holding IRCBL access does not let a DroneBL removal through.

- **The hostname path in `add`, `rem` and `view` was dead code.** The guard read
  `![isValidIP $ip] && {set ip [dns:lookup $ip]} eq "error"`, where
  `{set ip [dns:lookup $ip]}` is a braced *string* and never equals `"error"`.
  The assignment never ran, so a hostname was never resolved and the clause was
  always false. DroneBL survived it because `::dronebl::submit` resolves
  internally; `ircbl:query` received the unresolved hostname. The lookup now
  happens, and its result must be a valid IP, so a name that does not resolve
  is rejected rather than submitted.

- `add`'s comment index was fixed at 3 regardless of the optional channel
  argument, so `add #dallas dronebl ip 1.2.3.4 drone detected` stored the IP
  itself as the start of the comment.

### Upgrade notes

- If any account below `cfg(dronebl:lvl)` (default 500) has been relying on
  `add dronebl`, it will now be refused. Raise that account's level or lower
  `dronebl:lvl` deliberately.
- A hostname that does not resolve is now rejected by `add`/`rem`/`view`
  instead of being passed through. This is the intended behaviour of the
  original guard.

---

## Release — revision 2026092700

The openai plugin works as of the previous release; these make its answers
correct and let it use a current model.

### Fixed

- **The model was never told the date.** A language model has no clock, so
  `ask what year is it` answered from its training data ("It's 2023!"), and
  changing `ask:model` made no difference. The system message now carries the
  current date on every request, appended to the configured `cfg(ask:system)`
  role — or sent on its own when none is set, which previously meant no system
  message at all.

- **`temperature` was sent to models that reject it.** The request always
  included `"temperature": [cfg:get ask:temp]` (0.7 by default). The GPT-5
  generation and the o-series accept only the default and refuse the parameter:

      openai error: Unsupported value: 'temperature' does not support 0.7 with
                    this model. Only the default (1) value is supported.

  That made every newer model unusable — which matters, because those are the
  ones with a recent knowledge cutoff (the GPT-5.6 family: February 2026, against
  October 2023 for `gpt-4o` and `gpt-4o-mini`, which is why the bot still named
  the previous US president). A new `ask:json` helper omits the parameter for
  those models and for an empty `ask:temp`; older models are unaffected. Used by
  both `openai.tcl` and `summarise.tcl`.

### Upgrade notes

- Knowing the date does not give the model knowledge of events after its training
  cutoff. For current-events answers, set a model with a recent cutoff, e.g.
  `conf ask:model gpt-5.6-luna` — which is also cheaper than `gpt-4o`. Check what
  your account offers via the API's `/v1/models` listing before choosing.
- `conf` writes to the Armour config file, so a model change survives a restart.

---

## Release — revision 2026092600

Follow-up round: the openai plugin never worked (two separate causes, below),
plus fixes for issues found while running the previous release and the
remaining hardening items.

### Security

- **Password written to the command log.** `set pass <password>` logged the raw
  command. The handler computed a masked value (`"pass"`) specifically to avoid
  this, then logged the raw argument anyway. `cmdlog` is readable via `showlog`
  (level 500). It now logs the masked value. *(Existing `SET` rows in `cmdlog`
  may still contain passwords — worth clearing.)*

- **Passwords are now salted and iterated.** Unsalted MD5 is fast to attack
  offline and identical for two users who choose the same password. New hashes
  are a random 16-byte salt (from `/dev/urandom`) plus iterated SHA-256, stored
  as `sha256:<iterations>:<salt>:<hash>`. Old MD5 hashes keep working and are
  re-stored salted on the user's next successful login, so **nobody has to reset
  a password**. Only an *exact* match upgrades — a legacy (list-parsed) match
  encodes a mangled form, and re-saving the typed text could lock the user out.
  Iterations are 1000 (~0.25s per check): eggdrop is single-threaded, so a much
  higher count would stall the bot on every login.

- **`db:qbind` — SQL with bound parameters.** Values are passed to SQLite as
  data, so nothing in them can alter the statement: no escaping to remember, and
  quotes or semicolons in user input are stored verbatim. The sites taking
  free-form input that were not escaped (the `ignores` lookup/delete by id, the
  `levels` update in `moduser`) are converted. The remaining queries are migrated
  incrementally, and `tests/sql.test` now fails if the number of unescaped string
  interpolations rises above its recorded baseline.

### Fixed

- **Timed bans survive a restart.** A `kickban` scheduled its unban with an
  eggdrop `timer`, and `mode:rem:b` removes the matching `(auto)` blacklist entry
  when that ban is lifted. Timers are lost on restart or rehash and nothing
  re-armed them, so a ban pending at that moment — and its entry — stayed
  forever. A `tempbans` table now records each timed ban; at startup whatever is
  overdue is lifted and the rest re-armed. X bans are unaffected (X holds their
  own duration).

- **`add` accepted unrecognised methods.** `add black i <ip>` created an entry
  with the method stored literally as `i`: the switch maps `ip`/`net`/`mask` to
  `host` but had no `i`, and the `usage` flag its default branch sets was never
  checked. `scan:match` implements only host, user, regex, rname, text, country,
  asn, chan and last, so such entries were **inert** — present in the list,
  matching nothing, with no indication. `i` is now accepted, and an unrecognised
  method or list is refused with the syntax line. *(Any existing entry with a
  bogus method is inert and should be removed with `rem <id>`.)*

- **Catch-all bans reported as blocking a whitelist entry.** A ban mask whose
  host part is a bare `*` (i.e. one targeting a nick or ident, such as
  `*nick*!*@*` or `*!*~ident@*`) matched every host, so it was listed for every
  whitelist host entry — and `-unban` would have lifted it. Such bans are now
  skipped; host wildcards that are not bare (`*!*@*.example.org`) still count.

- **A repeat `add … -unban` reported an error.** Repeating the add is the
  documented way to lift blocking bans, so the entry already existing is the
  expected case. It now reports what `-unban` did and stops, instead of
  following the success with "a matching entry already exists". Also fixes
  subject–verb agreement in the note ("1 ban still **blocks** this").

- **HTTP failures raised `can't read "tok"`.** Every guarded request used
  `catch {set tok [http::geturl …]} error` and then used `$tok`; when the request
  threw (DNS failure, refused connection, TLS error) `tok` was never set, so the
  intended "could not open socket" message became a Tcl error in `bgerror` — and
  the five `*:errors` handlers called `http::cleanup` on it as well. Fixed at all
  10 call sites and in every handler.

- **Plugin procedures landed in the wrong namespace (`::arm::arm`).** The plugin
  loader runs inside `::arm`, and six plugins opened with a *relative*
  `namespace eval arm {`, which nests there — so every proc they defined became
  `::arm::arm::ask:query` rather than `::arm::ask:query`. The plugin loads
  without error and prints its banner (its debug calls are fully qualified and
  resolve), but nothing can find its procs, so its commands are disabled,
  `modchan` reports "the plugin must be loaded", and its cron binds fire into
  undefined commands every hour (`invalid command name "::arm::ask:cron"`).
  Fixed in `aidle`, `humour`, `ninjas`, `openai`, `speak` and `summarise` by
  declaring `namespace eval ::arm {`. Plugins that declare no namespace at all
  (`seen`, `quote`, `weather`, `tell`, `polls`) were never affected.

- **Plugin-dependent commands were stripped before their plugin loaded.**
  `armour.tcl` removes `addcmd` entries whose plugin is absent, deciding by
  looking for the plugin's procs — but those checks ran ~65 lines *above* the
  plugin loader, when nothing had been sourced yet. So `ask`, `and`, `askmode`,
  `image`, `speak`, `joke`, `gif`, `score` and `seen` were unset on every start
  regardless. The symptom: the plugin loads and its procs exist, yet the command
  does nothing and `array get arm::addcmd ask` is empty while neighbouring
  entries are present. The block now runs after the loader, immediately before
  `loadcmds`.

- **Stale binds from unloaded plugins.** eggdrop keeps binds in the interpreter,
  so a bind registered by a plugin outlives that plugin across a rehash and
  fires forever against a command that no longer exists. `binds:sweep` now runs
  120 seconds after load and unbinds any whose target is undefined, logging each
  one. `summarise.tcl` also bound `ask:cron`/`ask:cron:image` (copied from
  `openai.tcl`) without defining them — removed; with both plugins loaded they
  were bound twice, running the cleanup twice an hour.

- **`dbchans` corrupted by a mode change on an unregistered channel.** Seen as
  `key "chan" not known in dictionary` from an unrelated consumer (the `seen`
  plugin, on an ordinary `+o`). `mode:add:D`, `mode:rem:D` and `flud:lock` take
  the channel id from a `dict filter` that yields `""` when the channel is not
  registered, and `modchan` takes it from a database lookup it never checked;
  writing `dbchans` with that empty key created an entry holding only the
  setting and no `chan`. 31 places read `chan` out of that dict, so the next one
  to iterate it threw. The lookups now reduce the id to a scalar and every write
  checks the entry exists; `modchan` refuses an unregistered channel. The same
  guard is applied to `dbusers` in `userdb:login`/`userdb:logout`, which could
  produce an entry with no `user` key the same way.
  *(`dbchans` is rebuilt from the database at load, so existing corruption
  clears on restart; to clear it live:
  `.tcl set ::arm::dbchans [dict remove $::arm::dbchans ""]`)*

- **`conf` routing.** The exact-vs-mask decision fetched the value, so a mask
  query (`conf *auth*`) made `cfg:get` emit a spurious `config error -- setting
  not found`, and an exact query for one of the nine empty-by-default settings
  was misreported as "no matching setting(s) found". It now tests existence.

- **`add`'s advisory notes cover every channel a global entry applies to.**
  For a `*` entry the notes previously reported only the channel the command was
  typed in; they now aggregate across every channel the bot is on (capped at 20),
  and work when the entry is added by private message.

### Added

- **Database indexes.** 26 tables had none, so every lookup by a non-key column
  was a table scan — `settings` on nearly every config read, `levels` on every
  permission check. 16 indexes are created at startup with
  `CREATE INDEX IF NOT EXISTS`, so existing databases pick them up on next load.

- **`tests/version.test`** checks `filecount` in `.version` against the files
  tracked in git (a stale value makes `update install` hang on other bots or
  install a partial tree) and sanity-checks the `revision` format.

### Upgrade notes

- **No password resets needed.** Users migrate to salted hashes automatically as
  they log in.
- The web dashboard's login now uses the shared verifier, so it accepts both hash
  formats. Its password reset writes the new format.
- First load creates the `tempbans` table and the indexes automatically. Back up
  `db/<bot>.db` beforehand as usual.
- `ban:restore` runs 90 seconds after load and will lift bans that expired while
  the bot was down.
- Review existing list entries for bogus methods (`view <id>`); anything outside
  the supported set never matched anything.
- The openai plugin (and `speak`, `humour`, `ninjas`, `summarise`, `aidle`) can
  now actually be used. Each still needs its `addplugin` line, its `addcmd`
  lines, its `cfg(...)` settings, and — for openai — `modchan <chan> openai on`.

---

## Release — revision 2026092300

### Security

- **Remote command execution via `conf` / `deploy` (level 500).**
  Config files were written with `exec sed -i "s|…|<value>|"`. A value
  containing `|` could close the expression and add GNU sed's `e` command,
  running an arbitrary shell command as the eggdrop user
  (`conf <setting> x|;e <command>;#`). Config writes are now done in Tcl with an
  atomic temp-file rename; nothing is passed to a shell. Values are written as
  quoted Tcl literals so they cannot execute when the config is sourced at
  startup. `deploy` now validates the bot name, network name, setting names and
  setting values. *(Requires a level-500 account.)*

- **Privilege escalation via unescaped settings SQL (level 450).**
  `modchan` built its settings `UPDATE` with the value unescaped (the adjacent
  `INSERT` escaped it; the `UPDATE` did not), allowing a channel manager to
  inject SQL — e.g. raise their own global level to 500. The same unescaped
  pattern affected `moduser`/`set` for `city` and `tz`. All settings writes now
  pass values through `db:escape`. *(Requires a level-450 account.)*

- **Database/file truncation via the login command (pre-auth).**
  `userdb:encrypt` hashed passwords with `exec echo $pass | md5sum`. Because
  `exec` treats a leading `>` as a redirection, an unauthenticated user could
  send `login <user> >armour/db/<bot>.db` and truncate any file the bot could
  write. Hashing is now done in-process with tcllib `md5`; existing stored
  hashes remain valid. *(Exploitable pre-authentication.)*

- **Password written to the command log.** `set pass <password>` logged the raw
  command. `userdb:cmd:set` computed a masked value ("pass") specifically to keep
  the password out of the log, then logged the raw argument anyway. The command
  log is readable via `showlog` (level 500). It now logs the masked value.
  *(Existing `SET` rows in `cmdlog` may still contain passwords — worth clearing.)*

- **Secret disclosure via `conf`.** An exact query for a config-stored secret
  that holds a value — e.g. `conf ask:token`, or any set API key — printed the
  value to the channel; the protected list previously applied only to
  mask/pattern queries. Secrets are now hidden on exact queries and
  "already set" replies over non-DCC, covering `auth:pass`, `auth:totp`, all
  `*:key`/`*:token`/`*:org` settings (including `dronebl:key`, previously
  missing from the hand-written list), and any future
  `*:key`/`*:pass`/`*:token`/`*:secret`/`*:totp`.
  (Note: `auth:pass` is stored per-user in the database and is empty in the
  config, so `conf auth:pass` never reached the printing path on a normal
  setup — the disclosure applied to config-stored secrets with a value.)

---

### Fixed

#### IPv6 / networking

- **`cidr:match` mishandled compressed IPv6.** The `::` expansion counted
  colons incorrectly and produced 112 bits instead of 128, so a blacklist entry
  matched or missed depending on how the address was written. IPv4-mapped
  addresses (`::ffff:…`) threw. IPv4 matching gained input validation
  (`1.2.3.260` and malformed input no longer match or throw). Rewritten around a
  single `ipv6:expand` helper.

- **`ip:reverse` truncated compressed IPv6** the same way, producing 28-nibble
  names instead of 32. This built the query name for **every DNSBL and Team Cymru
  lookup**, so IPv6 clients silently skipped DNSBL checks and returned no country
  or ASN. Now shares `ipv6:expand`.

- **`geo:ip2data` mis-parsed multi-origin ASN records.** `split $answer " | "`
  split on a character set rather than a delimiter, so a prefix announced by
  more than one AS shifted every field and blanked the country/ASN. Now parses
  on the pipe and validates the field count.

#### WHO / scanning

- **`raw:genwho` (352) parsing.** The reply was parsed as a Tcl list, so a
  realname containing an unbalanced brace or quote threw and the client was
  **never scanned** — a way to bypass all checks. It also dropped the first word
  of every realname (wrong field index) and wrapped the realname in extra list
  quoting (the `{{{}}}` seen in logs). Now parsed as text via a shared
  `raw:parse:352`; realnames arrive verbatim.

- **`userdb:raw:genwho` (352)** shared the same unsafe list-parsing and had its
  channel field omitted (shifting every field by one). Now uses
  `raw:parse:352`.

- **`arm::scan` name shadowing.** A hotfix helper used the unqualified `scan`
  command inside the `arm` namespace, which resolves to the bot's own
  `arm::scan` and aborted the scan of any IPv6 client reaching a CIDR entry.
  Qualified as `::scan`.

#### TOTP (X login)

- **TOTP token generation.** The X login shelled out to `oathtool --totp
  <secret>`, which reads its argument as **hex** unless given `-b`; a base32
  secret (as documented) was rejected, aborting the login, and a base32 secret
  using only hex characters silently produced a wrong code. The secret was also
  exposed on the process command line. Now generated in-process with the
  bundled RFC 6238 implementation; `oathtool` is no longer required. Verified
  against RFC 4226/6238 vectors and `oathtool`.

#### Passwords

- **`newpass` / `login` lockout.** The two commands extracted the password
  differently (`[lrange]` vs `[join [lrange]]`), so any password containing
  `$ ; [ ] \ "` or a leading `#` was hashed one way when set and another way at
  login — locking the user out. Passwords are now taken verbatim everywhere via
  new `arg:word` / `arg:tail` helpers. Hashes stored by older versions are still
  accepted (both legacy forms are tried), without rewriting them.

- **Silently altered passwords.** Backslashes, braces and quotes were stripped
  from passwords (`back\slash` became `backslash`). Now stored as typed.

- **`randpass`** could emit `\` (breaking generated passwords) and never chose
  the last character of its set (off-by-one). Fixed.

- **Remote `logout`** with another user's password threw (read an unset
  variable) and would have logged out the requester instead of the target. Now
  logs out the target.

#### Command text (reasons, topics, messages, values)

- **`kick`, `ban`, `topic`, `say`, `black`, `add`** list-parsed their
  reason / topic / message / value, which rewrote `\ { } "`. They now use
  `arg:word` / `arg:tail` and preserve the text exactly (inner spacing kept;
  ends trimmed). `db:add` and the entry readers were made list-safe to match.
  *(An unbalanced `{` or `"` still makes these commands error in their logging
  step — see Known open items.)*

- **`set` values** (greet, city, email, …) are stored as typed.

#### Command handlers (robustness)

- **Log lines no longer list-parse the argument.** 74 log lines across the
  command handlers built their entry with `[join $arg]`, so text containing an
  unbalanced `{` or `"` still threw at the logging step, at the end of the
  command. All now use `[string trim $arg]`.

- **`say -a`** terminated the CTCP ACTION with `\002` (bold) instead of `\001`,
  emitting a malformed action.

- **`mod`** stored the SQL-escaped value in the in-memory entries dict, so an
  edited reason like `don't spam` showed as `don''t spam` until the next restart
  (the database row was correct). Its argument parsing is now verbatim too.

#### Autotopic

- **`raw:topic` (332)** read the channel topic back through `[lrange]`, altering
  topics containing `[ $ \` or runs of spaces, so autotopic re-set the topic on
  **every check** even when it already matched. The topic is now read verbatim.

#### `conf` / `deploy` bugs (beyond the security fix)

- `&` in a `conf` value was replaced with the previous line contents (sed treats
  `&` specially); now stored literally.
- `deploy`'s `{realname=I am a string}` multi-word syntax never worked (two
  `join`s flattened it); fixed.
- `deploy`'s per-setting network override used `lsearch` with its arguments
  reversed and was always ignored; corrected to `lsearch -glob`.
- `conf` decided exact-setting vs mask by fetching the value, so a mask query
  (`conf *auth*`) made `cfg:get` emit a spurious `config error -- setting not
  found` to the report channel, and an exact query for an empty-by-default
  setting (nine ship empty, including `auth:pass`) was misreported as "no
  matching setting(s) found". The gate now tests existence (`info exists`), so
  masks raise no error and empty settings route to the exact branch. *(Both
  pre-existing; surfaced while verifying the secret-hiding above.)*

---

### Added

- **`tests/`** — a `tcltest` suite for every fix above, plus `tests/run.sh` to
  run them all (exits non-zero on failure). Suites: `cidr`, `who`, `topic`,
  `totp`, `encrypt`, `auth`, `reason`, `sqli`, `conf`.
- **`add` now reports what a new entry will do.** After a successful
  host/user/regex add it prints advisory notes (never blocking the add):
  which users currently on the channel the entry matches, which entries of the
  opposite list type it overlaps, and — for a whitelist host entry — which
  active channel `+b` bans would still block it. For a global (`*`) entry the
  notes aggregate across every channel the bot is on (capped at 20), so they
  reflect everywhere the entry actually applies; adding a global entry by
  private message reports on all channels too. Repeating the add with
  `-unban` lifts those bans (via `mode:unban`, honouring the channel's
  configured method). The `-unban` flag is stripped before parsing, so it never
  lands in the value, action or reason.

- Helper procedures: `ipv6:expand`, `ipv4_to_binary`, `raw:parse:352`,
  `arg:word`, `arg:tail`, `conf:sensitive`, `conf:literal`, `file:setline`,
  `file:hasline`, `entry:matches`, `add:matchusers`, `add:conflicts`,
  `add:blockingbans`.

---

### Upgrade notes

- **Existing password hashes keep working.** No user needs to reset a password.
  The web dashboard's login was not changed, so a user whose password contains
  `$ ; [ ] #` may need to `newpass` again before web login accepts it.
- **IPv6 clients are now actually scanned** (DNSBL / country / ASN). Country- and
  ASN-based list entries that never matched IPv6 clients will start matching —
  review broad entries before deploying to a busy channel.
- **TOTP secret must be base32.** If the bot logs into X with TOTP and the
  secret was stored as hex (the only format the old code accepted), convert it:
  `echo -n '<HEX>' | xxd -r -p | base32`, and put the result in `auth:totp`.
- `oathtool` is no longer a runtime dependency.
- Back up `db/<bot>.db` before upgrading, given the security fixes.

---

## Not included / known open items

These remain open as of the Unreleased section above:

- **IRCBL support is not implemented.** `ircbl:query` is called in three places
  — `add ircbl`, `rem ircbl`, and the scan/ban path — but is defined nowhere in
  the tree, so each call raises `invalid command name "ircbl:query"`. The third
  site is the one that matters: it is reached through the per-entry `ircbl` flag
  (`mod <id> ircbl on`, or `rbl on`), not through `cfg(ircbl)`, so setting that
  flag on any blacklist entry makes every subsequent ban from it throw after the
  kickban. The two manual sites also disagree on arity with each other.
  Separately, `cfg(ircbl:net)` is referenced by the IRCBL delete query and is not
  defined either. Either implement the feature or fence off all three call sites
  and the `mod` flag; until then, do not set the `ircbl` entry flag.

- **TLS certificate verification is not enabled** on any HTTPS connection,
  including the GitHub-based updater. Traffic interception could deliver
  malicious update code. No account required — highest-priority remaining item.
- **Nothing re-scans a channel on a timer.** A newly added blacklist entry
  catches everyone joining from that moment, but clients already present are only
  matched when `chanscan` is run by hand; it has no caller but the command
  handler. Reusing `chanscan` on a timer would be the wrong fix — it re-issues a
  full `/WHO` and repeats a DNSBL lookup and a port scan per client per pass, for
  people who have not changed. A narrower sweep matching known clients against
  blacklist entries only, from the existing WHO data, costs nothing worth
  measuring.

- **Every command logs its channel twice** when one is named explicitly:
  `set log "$chan [string trim $arg]"` appears at 33 sites and `$arg` is never
  stripped of the channel argument, giving `add #chan #chan black text …`.
  Cosmetic, and invisible before the dispatcher fix, since `c <cmd> #chan` never
  resolved a channel at all. Fixing it means touching 33 lines or changing what
  `$arg` holds after the channel is parsed.

- Most SQL is still built by string interpolation; `db:qbind` exists and the
  count is ratcheted, but the bulk of the migration is outstanding.
- Updates have no signature/checksum verification.
- Unbounded growth of some per-nick state arrays; no RFC-1459 casemapping; the
  ircu `raw:who` (354) parser has the same list-parsing issue as 352; the
  bundled `openai` plugin's `image` command has an SSRF issue (dormant unless
  loaded).
