# Changelog

## v1.2.0

**Tied-prisoner awareness.** The auto-get-up timer now recognizes a companion mod's "tied" state
(e.g. Baka Integration's Tie Up / Untie actions): a bound victim never auto-recovers on the timer —
the tie runs on its own game-time clock instead, and only lapses into a normal down (fresh timer)
once that clock expires on its own.

**Witness-gated auto-recovery.** The unattended NPC auto-get-up timer no longer fires while anyone
able-bodied — the player included — is standing within ~7m of the victim; it postpones a minute at
a time instead. An abandoned down only truly recovers once nobody's around to notice.

**Vanilla-bleedout net, reinstated.** Deleted in v1.1.0 as a dead code path after an empirical test
caught nothing — then reappeared as "an NPC recovers instantly": an essential/civilian actor's
vanilla bleedout, which Acheron's kill-hook never sees (essentials never take the killing blow),
now gets folded into the same hold/recovery/witness rules as everyone else. Combat-scoped this
time (only runs during a fight or within 15s of one ending), so idle cost stays zero; the player
alias kicks the poll the instant combat starts so the very first bleedout isn't missed.

**Pose-reassertion net.** Some third-party animation mods (reported: "Too Tired To Move") force
their own idle onto a downed actor for a while, silently overriding the down/tied pose the moment
a scene ends. The hold-poll now resends the same pose every ~15s for as long as an actor is down,
so it wins the pose back instead of the actor visibly drifting into someone else's forced idle.

**Idle heartbeat removed entirely.** The old always-on keepalive poll is gone — the hold-poll now
only self-arms while actually managing someone or scoped to the combat-bleedout window; down-events
and the combat-start kick own its liveness from cold. Idle cost is genuinely zero self-driven ticks.

## v1.1.0

**Strict sanctioned recovery.** Nobody recovers "because nobody's around" anymore — the proximity
auto-release is gone entirely. The only ways up: being helped, the player's get-up key QTE, winning
any struggle QTE, and (NPCs only) a new MCM **Auto Get-Up Timer** (default 600 s) that caps an
abandoned down and resets whenever anyone interacts with the victim.

**Get-up key hardening.** Hold-to-charge bar (via Baka Integration's plugin + PrismaUI when
present), a real win/lose QTE, and a mid-interaction guard: the key no longer fires while a struggle
or scene owns the player — that interaction's own QTE is the escape route there.

**The park design.** A victim who loses a struggle rides Acheron's defeat state seamlessly through
scene prep and the scene itself (OSimpleDefeat-style) — no more unprotected handoff windows where
attackers could re-aggro someone mid-transition. The consequence script now recognizes a deliberate
park (Held + Locked) and steps aside without rescuing it out from under the interaction.

**Combat actually leaves the downed alone.** Attackers holding a stale combat lock on a body they
already downed get it cleared on every down/re-assert (loaded-area sweep via Papyrus Extender, now
a hard requirement). Balanced native calls: `DefeatActor` only fires when Acheron doesn't already
track the actor — closes a potential native control-lock leak and stops the collapse animation
replaying on re-asserts.

**Player recovery leaves you actually functional.** Recovery runs a full control sanitizer
(controls, AI-driven flag, restraints, lingering pacify) and additionally routes the player through
Baka's recovery when present, so control locks owned by the other script get released too. The
"Acheron insists" rule ends the down/up/down loop: after Acheron's own clock rescues the player a
second time in one cycle, the recovery is accepted instead of fought.

**Performance pass.** Deleted the permanent background bleedout cell sweep (empirically never
caught anything — every down was already claimed by Acheron + the adoption net), deleted dead
threat-scan helpers, slowed the idle heartbeat to 15 s, and gated all traces behind a new MCM
**Enable Debug Logging** toggle. Idle cost while nobody is down is now effectively zero.

**MCM.** Added: Auto Get-Up Timer, Enable Debug Logging. Removed: the now-meaningless Nearby Radius
and recovery-confirm settings.

## v1.0.0

First tagged release.

**Added:** native AcheronNG "Hunter's Pride" option menu integration. Baka Integration's downed-victim
actions (Escalate / Investigate / Inspect / Stand Back / Help Up) previously only showed up in its own
separate PrismaUI power menu — plain vanilla Activate (E) on a defeated actor never offered them at all.
Registers the same five actions into AcheronNG's own native menu (the one other consequence mods like
OSimpleAssault already plug into), so they show up on ordinary E/activate too. Only registers if Baka
Integration is actually present (`SNBaka.Present`); a no-op otherwise. Companion fix: a combat-downed
actor stays `IsInCombat()=True` the instant they hit the ground, which silently blocks vanilla Activate
from prompting at all — `_CueDowned` now calls `StopCombat()` on them at down-time so the menu can
actually appear.

**Fixed:** repeated "downing" replay. `OnActorRescued`'s two premature-rescue paths (still `SNBaka.Captive`,
or someone able still nearby) call `_DownActor` every time AcheronNG's own clock retries — which used to
replay the *entire* down sequence each time (re-queuing Baka's creature-pounce check, re-firing the
SkyrimNet "acheron_downed" narration, re-tracking the aggressor), even though the victim never actually
got up in between. In testing this looked like the player repeatedly collapsing over and over while a
creature simply loitered nearby. `_DownActor` now only replays the full cue on a genuinely fresh down;
a re-assert on someone already held just refreshes AcheronNG's own state/timer silently.

**Fixed:** `OnActorRescued` only ever checked `SNBaka.Captive` before honoring AcheronNG's own auto-release
timer. A follower adopted via `_ScanForUntrackedBleedout` (a plain vanilla bleedout, never flagged
Captive) could get released by that timer while a live creature stood right next to her. Now applies the
same "is anyone able still nearby" witness check (`_NearbyThreat`) here too, regardless of which of the
two clocks (ours or AcheronNG's own) fires first.

**Fixed:** `_NearbyThreat`'s witness check is blind past the actor's own cell. Dungeon/den layouts are
almost always split across multiple linked cells, so a downed victim could get auto-recovered with
several witnesses standing just out of the same-cell sweep's reach. Added a `Game.FindClosestActorFromRef`
cross-cell fallback (`_ScanNearbyThreat`), mirroring the same technique Baka Integration's own creature
search already used for this exact blind spot.

**Changed:** vanilla-bleedout victims adopted by `_ScanForUntrackedBleedout` are now handed to AcheronNG
proper (`Acheron.DefeatActor`) instead of being tracked in a separate parallel `SNAcheron.AdoptedHeld`
list. That side list made this whole class of actor invisible to `Acheron.GetDefeated()` — precisely how
one slipped past the `OnActorRescued` witness check above before that fix existed. Folding them into real
AcheronNG-defeated state means every tick/rescue/witness-check path that already covers everyone else now
covers them too, automatically. Also gave this scan its own fixed cadence (`fBleedoutScanSeconds`, 3s)
instead of piggybacking on the "someone's already held" fast/slow toggle, so a fresh bleedout with nobody
else currently tracked doesn't sit unnoticed for up to the old 15s idle interval.

**Fixed:** a captive could get silently freed out from under an intended captivity. AcheronNG fires
`OnActorRescued` on its own internal defeat-duration clock, completely independent of what Baka
Integration (or this mod's own narrative) is doing with that victim at the time. If Baka still
considered them a captive (`SNBaka.Captive`) — set after an escalation scene or a Capture, meant to
only end via Release, HelpUp, or a genuine struggle-escape — AcheronNG's own clock could still rescue
them regardless, undoing the captivity for no narrative reason. `OnActorRescued` now checks that flag
and re-establishes the hold immediately if it's still set, so AcheronNG's own clock can no longer cut
a captive loose mid-scene-aftermath. (Companion fix on the Baka Integration side: `_ForceRecover` — the
function behind Release/HelpUp/Stand Back — now actually clears `SNBaka.Captive`, which previously only
a genuine struggle-escape did; without that, a legitimate release would have looked identical to "still
captive" to this same check.)

**Fixed:** the get-up hotkey (default `,`) used to refuse to even attempt its self-rescue QTE whenever
`SNBaka.Locked` was set on the player — which stays set for the player's *entire* time in a Baka
ground window or escalation scene, not just during active animation. In practice this meant the key
didn't work during ordinary narrative beats (an aggressor deciding what to do, a follower negotiating,
etc.) — exactly when a player might reasonably want an escape valve. It now only defers to an
*actively running* menu/QTE (`Utility.IsInMenuMode()`), and otherwise works any time the player is
genuinely downed, regardless of what else is happening narratively. This key is a deliberate wildcard:
it's the one way past "nobody recovers with a threat still around" (see `_NearbyThreat` above) — a skill
check the player can always attempt, not something a lingering threat or a slow-to-resolve scene should
be able to withhold.

**Core behavior in this release** (present since the mod's initial write-up, not new in v1.0.0, but
worth stating for a first release):
- Registers as a proper AcheronNG consequence — competes fairly with other consequence mods (e.g.
  YameteKudasai) by priority/weight, never monopolizes Acheron's own selection.
- Holds and narrates a defeated actor through SkyrimNet: an initial "X is down" cue naming concrete
  follow-up actions, then periodic reminders so a slow LLM turn doesn't let the moment go silent.
- Player aggressor tracking uses a real `OnHit` hook (ground truth) rather than an AI-state snapshot.
- Temporarily forces `Essential` for the duration of a hold so a stray hit doesn't kill the victim
  mid-scene, restored the moment they're released.
- Recovery strictly via one of three conditions (no blanket time cap): HelpUp, the area clearing out
  and staying clear for a configurable window, or the get-up hotkey.
- Optional creature hand-off with a configurable engagement chance, when Baka Integration is present.
- Fully standalone: every cross-mod check (with Baka) is a soft StorageUtil key or mod event, never a
  hard script reference either direction.
