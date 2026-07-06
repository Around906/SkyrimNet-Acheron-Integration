# Changelog

## v1.0.0

First tagged release.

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
genuinely downed, regardless of what else is happening narratively.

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
