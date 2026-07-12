<p align="center">
  <img src="banner.svg" alt="SkyrimNet Acheron Integration" width="100%">
</p>

<p align="center">
  <em>LLM-narrated "defeated, not dead" hold &amp; recovery for
  AcheronNG +
  <a href="https://goncalo22.github.io/SkyrimNet-GamePlugin/Installation%20Guide/skyrimnet-installation/">SkyrimNet</a>.</em>
</p>

> ⚠️ **Adult-adjacent content.** This addon manages a defeated/helpless hold state that other NSFW
> addons (e.g. Baka Integration) can act on. It does not itself play sexual content.

See [CHANGELOG.md](CHANGELOG.md) for release history. Current version: **v1.2.0**.

---

## What it does

This is an AcheronNG **consequence plugin**: when Acheron picks it for a combat defeat (competing
fairly with other consequence mods like YameteKudasai, by priority/weight — it never monopolizes
Acheron's own selection), it takes over the "what happens to this beaten actor now" moment and
narrates it through SkyrimNet instead of silently teleporting/fading them.

- **Holds & tracks** the downed actor (player or NPC), remembering who/what actually downed them —
  for the player, via a real `OnHit` hook (ground truth), not just an AI-state snapshot.
- **Narrates it**: fires an initial "X is down" SkyrimNet event naming concrete follow-up actions,
  then periodic reminder cues (interval configurable) so a slow LLM turn doesn't let the moment go
  silent.
- **Recovery is strictly sanctioned** — nobody stands up "just because":
  - Someone actually helps them up.
  - The player holds a **get-up hotkey** (default `,`) for 3 seconds to attempt a self-rescue QTE
    (with a hold-to-charge bar when Baka Integration's plugin + PrismaUI are present). Unavailable
    while a struggle or scene owns the actor — that interaction's own QTE is the escape route there.
  - Winning any struggle QTE.
  - **NPCs only**: an MCM auto-get-up timer (default 600 s) caps how long an abandoned, unattended
    down can last — it resets whenever someone interacts with the victim, so it never expires
    mid-scene. The player never auto-recovers.
  - That timer is also **witness-gated**: it won't fire while anyone able-bodied (the player
    included) is standing within ~7m — it just postpones a minute at a time until nobody's around.
  - A companion mod's **tied/bound state** (e.g. Baka Integration's Tie Up) suspends the timer
    entirely — bound victims recover on the tie's own clock, not the auto-get-up one.
- **Keeps combat off them** while held, through Acheron's own defeat state — attackers disengage,
  and lingering combat locks on the body are actively cleared. Deliberately **no artificial
  invulnerability** beyond that: the downed keep their vanilla mortality by design.
- **Optional creature hand-off** — periodically offers a nearby beast the chance to claim a downed
  victim instead of a clean recovery. This mod only provides the *hook*: a `SNBaka_TryCreatureOnDowned`
  event fired at a configurable chance/interval, and nobody listens for it unless Baka Integration
  is installed (see below — this one's effectively Baka-only in practice).

## What to expect

Once it's installed, a "death" you'd normally never see again becomes a moment SkyrimNet can
actually narrate and let characters react to. A few concrete scenarios:

- **You lose a fight.** A bandit finally drops your health to zero — instead of the load-screen,
  you collapse. SkyrimNet fires a cue naming the bandit as your aggressor and the beat resolves
  narratively: they can talk to you, your follower might step in and negotiate on your behalf, or
  nothing happens for a while and you just... lie there, genuinely helpless, until someone acts or
  you risk the get-up QTE yourself.
- **You watch someone else lose one.** Two NPCs fight near you and one goes down — you're not
  involved, but you'll see it narrated ("X stands over the beaten Y") and can choose to intervene
  or just watch it play out.
- **A beast is nearby when someone drops** *(requires Baka Integration — see below)*. Instead of a
  clean recovery, there's a chance (tunable in the MCM, off by default territory if you set it to 0)
  the downed victim gets handed to a creature encounter instead of just standing back up —
  repeatable, so it can genuinely keep happening as long as the chance keeps hitting and nothing
  resolves it.
- **You're stuck and want out.** Nobody's helping you up — hold the get-up key (`,` by default) for
  3 seconds and take your chances on a self-rescue QTE. Available any time you're simply downed;
  only an actively running struggle or scene (which has its own QTE) takes precedence over it.
- **It doesn't always trigger.** AcheronNG chooses between every registered consequence (this mod,
  YameteKudasai, others you have installed) by its own priority/weight — a defeat that would fit
  this mod might get handled by a different one instead. That's intentional; this mod is a
  participant in Acheron's system, not a replacement for it.
- **With vs. without Baka Integration installed:** alone, a downed actor is tracked, narrated,
  protected, and eventually recovers — nothing more happens to them. With Baka installed, whoever's
  standing over them can actually act (grope, choke, struggle, escalate to a scene, capture, etc.);
  this mod just supplies the "they're down and helpless" moment for that to happen in.

## What it does **not** do

- It does **not** play any sex/struggle/escalation animation itself — that's the job of whatever
  addon is registered to react to the hold (see **Recommended companion** below). Without one
  installed, a downed actor just gets narrated, held safely, and eventually recovers.
- It does **not** change AcheronNG's own defeat chance, thresholds, or who gets defeated instead of
  killed — that's entirely Acheron's own settings. This mod only decides what happens *after*
  Acheron has already chosen to spare someone.
- It is **not** a standalone framework — it's an AcheronNG extension and does nothing without it.

## Requirements

**Core**
- [AcheronNG](https://www.nexusmods.com/skyrimspecialedition/mods/175217) — the defeat-instead-of-death framework this extends. (Classic [Acheron](https://www.nexusmods.com/skyrimspecialedition/mods/108159) also exists — which one you want depends on your own setup; this integration was built and tested against **AcheronNG** specifically.)
- [SkyrimNet](https://goncalo22.github.io/SkyrimNet-GamePlugin/Installation%20Guide/skyrimnet-installation/) (+ SKSE64, [Address Library](https://www.nexusmods.com/skyrimspecialedition/mods/32444))
- [PapyrusUtil](https://www.nexusmods.com/skyrimspecialedition/mods/13048) — used throughout for cross-session/cross-mod state
- [powerofthree's Papyrus Extender](https://www.nexusmods.com/skyrimspecialedition/mods/22854) — loaded-actor enumeration used to clear stale combat locks on every down (the thing that stops attackers wailing on a body they already downed)
- **SkyUI** or **MCM Helper** *(Nexus link TBD)* — the MCM script (`SkyrimNet_AcheronIntegration_MCM.psc`) extends `SKI_ConfigBase`; without one of these it won't load and the in-game settings menu won't exist. (Not needed for the mod's core hold/recovery logic itself, only for the settings menu.)

**Optional (degrades gracefully if absent)**
- **Acheron Extension Library** *(Nexus link TBD)* / [Flash Games – Struggling QTE](https://www.nexusmods.com/skyrimspecialedition/mods/121909) — powers the get-up hotkey's self-rescue minigame. Without it, the QTE simply fails to start (no crash) and that one recovery path is unavailable; HelpUp and the NPC auto-get-up timer still work.
- [PrismaUI](https://www.nexusmods.com/skyrimspecialedition/mods/148718) + [Baka Integration](https://github.com/Around906/SkyrimNet-Baka-Integration-NSFW-Interactions)'s plugin — render the get-up key's hold-to-charge bar. Without them the key works identically; you just don't see the bar filling.

## Recommended companion

[SkyrimNet Baka Integration](https://github.com/Around906/SkyrimNet-Baka-Integration-NSFW-Interactions) — the addon
that actually plays paired struggle/escalation/sex-scene content on a downed victim. Install both
for the full loop: Acheron holds and narrates the defeat, Baka supplies what the aggressor can
actually *do* about it (grope/choke/struggle, escalate to a scene, capture, etc.), and creature
encounters get handed between the two automatically.

**They are independent, in both directions.** Each one checks whether the other is present
(`SNBaka.Present`) and only ever talks to it through shared StorageUtil keys and mod events —
never a hard script reference. Install just this one and downed actors are still tracked, narrated,
protected, and recoverable; install just Baka and its own QTE-based defeats are still fully handled
by itself.

**Creature escalation specifically is Baka's job, not this mod's.** This bridge only fires a
periodic "offer this downed victim to a nearby creature" event — it doesn't identify which
creatures are eligible, run any struggle, or play any animation. That's a deliberate split:
SkyrimNet's own actor detection misses a lot of creatures outright (many aren't recognized as
"actors" it tracks at all), so making creature encounters work reliably required a hand-built
per-species allowlist and animation-availability fallback logic on top of that gap — a fair amount
of the hardest work in this whole system. That logic lives entirely in Baka Integration. Without
Baka installed, the creature hand-off hook exists but nothing answers it, so it never does
anything observable in-game.

## Installation

1. Install AcheronNG, SkyrimNet, and PapyrusUtil above.
2. Install this mod with your mod manager, let it win conflicts for its own files.
3. Launch once so SkyrimNet loads the bundled trigger configs (`SKSE/Plugins/SkyrimNet/config/triggers/`) and Acheron registers the bundled consequence YAMLs (`SKSE/Acheron/Consequences/*/DownedSkyrimNet.yaml`).
4. (Optional) Install Baka Integration for the full struggle/escalation loop.

## Configuration (MCM)

- **Enabled** — master on/off switch
- **Reminder Cue Interval** — how often the "still downed" narrator reminder re-fires
- **Creature Check Interval** — how often the creature hand-off hook fires *(no effect without Baka
  Integration installed — see Recommended companion above)*
- **Auto Get-Up Timer** — NPCs only: the ceiling on an abandoned down (default 600 s); resets on
  every interaction with the victim, and never applies to the player
- **Get-Up Key** — rebind the self-rescue hotkey (default `,`, hold 3s)
- **Creature Pounce On Recovery** — allow a nearby beast to re-engage instead of a clean recovery
  *(Baka-dependent, see above)*
- **Creature Engagement Chance** — how often that hand-off is offered (0–100%); at 100% this loops
  indefinitely by design *(Baka-dependent, see above)*
- **Enable Debug Logging** — write detailed traces to the Papyrus log; keep ON while reporting
  issues, OFF for the lightest possible footprint

## Building from source

Papyrus-only, no compiled plugin. Scripts are in `Scripts/Source/`
(`SkyrimNet_AcheronIntegration.psc`, `SkyrimNet_AcheronIntegration_MCM.psc`,
`Downed_SkyrimNet.psc`, `SNAcheron_PlayerAlias.psc`). To recompile you'll also need minimal compile
stubs for the dependency APIs (`Acheron`, `SkyrimNetApi`, `StorageUtil`, `AELStruggle`,
`SPE_Interface`, `SKI_ConfigBase`) on the compiler's import path — these aren't bundled here since
they belong to their respective mods.

## Credits

- **AcheronNG** — the framework this extends
- **SkyrimNet** — the narration/action-calling framework this speaks through
- Frameworks — PapyrusUtil, Acheron Extension Library, powerofthree's Papyrus Extender

## Links

- GitHub: [SkyrimNet-Acheron-Integration](https://github.com/Around906/SkyrimNet-Acheron-Integration)
