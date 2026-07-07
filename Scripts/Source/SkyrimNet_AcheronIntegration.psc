Scriptname SkyrimNet_AcheronIntegration extends Quest
; ============================================================================================
; ACHERON <-> SKYRIMNET BRIDGE — persistent manager for the DOWNED STATE.
; ============================================================================================
; We are a proper Acheron PLUGIN: the consequence worker quest (Downed_SkyrimNet), selected by Acheron
; via SKSE/Acheron/Consequences/*.yaml (Teleport:false), marks a defeated victim "held" and fires the
; first cue. THIS persistent quest then owns the ongoing hold: it polls Acheron.GetDefeated() and, for
; each HELD actor (NPC or player; never creatures), keeps them down while any non-downed actor is near
; them (checked every fProximityCheckSeconds, confirmed empty after fConfirmSeconds), and separately
; repeats "X is downed" every fCueIntervalSeconds. Recovery also happens the instant something rescues
; them (help-up), or the instant a Baka action resolves the encounter (Release, or winning a QTE).
;
; Because we ride Acheron's own consequence selection (priority/weight) we COEXIST with YameteKudasai and
; any other Acheron mod — no global DisableConsequence, no teleport of our own. Acheron's Teleport:false
; on our consequence is what stops the "left for dead" teleport.
; Requires Acheron + SkyrimNet at runtime ONLY. Baka NOT required.

; ── MCM-tunable (stored in StorageUtil by the MCM; read each tick) ──
Bool  Property bEnabled             = True   Auto
; Recovery model: proximity is checked on its OWN fast cadence (fProximityCheckSeconds), independent of
; the narrative "still downed" reminder (fCueIntervalSeconds) — they used to share one timer, which meant
; recovery could only even START checking once every 30s. If nobody is near at a proximity check, we
; re-check fConfirmSeconds later; if STILL nobody, the actor gets up and is freed. Anyone showing up
; cancels the pending recovery. The reminder cue is purely narrative and never gates recovery.
Float Property fProximityCheckSeconds = 10.0  Auto  ; how often we check "is anyone near" for recovery
Float Property fCueIntervalSeconds  = 30.0   Auto  ; narrative "still downed" reminder cadence
Float Property fConfirmSeconds      = 10.0   Auto  ; after an empty proximity check, re-check this much later, then free
Float Property fNearbyRadius        = 700.0  Auto  ; "near" = an actual threat/witness in the room (~10m), NOT distant townsfolk
; A vanilla bleedout (essential follower hit 0 HP, no Baka/Acheron involvement) is only ever noticed by
; _ScanForUntrackedBleedout, called from this same OnUpdate -- confirmed gap from testing: OnUpdate's own
; idle cadence (below) was 15s, so a fresh bleedout with nobody else already being managed could sit
; undetected (no creature hand-off, no down-cue) for up to that long. The scan itself is one cheap
; single-cell sweep, so run it on its own short, fixed cadence instead of piggybacking on the "someone's
; already held" fast/slow toggle.
Float Property fBleedoutScanSeconds = 3.0 Auto
Bool Property bCreatureHandoff = True Auto  ; give Baka's creature-escalation pipeline one shot at a lone downed actor before freeing them (see _TickActor); Baka's own bCreatureEscalation/bCreatureOnPlayer still gate whether anything actually happens
; Rolled EVERY confirm cycle (not one-shot) once nobody able is around — controls how often a nearby
; creature even bothers trying, independent of Baka's own success-roll for the encounter itself. Can
; repeat indefinitely as long as the creature keeps re-engaging after each scene ends; at 100% this is a
; genuine infinite loop by design, not a bug — see _TickActor.
Float Property fCreatureEngageChance = 50.0 Auto
; Player self-recovery: hold the configured key for 3s while downed (by ANY means — Acheron hold OR
; Baka's own local ground window) to attempt a struggle QTE and stand up on your own, independent of
; any NPC/LLM ever calling HelpUp/Release. Player-only — NPCs have no keyboard to hold.
Int   Property iGetUpKey      = 51   Auto  ; DIK scancode, default comma (0x33)
Float Property fGetUpDifficulty = 70.0 Auto

Actor   _player
Keyword _kwNPC     ; ActorTypeNPC — humanoid filter, used by _IsCreature
Bool    _bGetUpQTERunning
Bool    _bGetUpQTEComplete
Bool    _bGetUpQTEWon

; ===================== registration + self-heal =====================

Event OnInit()
    _player = Game.GetPlayer()
    _Register()
    RegisterForSingleUpdate(10.0)          ; persistent hold-poll (idles slow until something is held)
    RegisterForSingleUpdateGameTime(0.2)   ; registration self-heal (Quest gets no OnPlayerLoadGame)
EndEvent

; Re-assert runtime-only registrations. Also called by the player alias on every load.
Function _Register()
    If !_player
        _player = Game.GetPlayer()
    EndIf
    If !_kwNPC
        _kwNPC = Game.GetFormFromFile(0x00013794, "Skyrim.esm") as Keyword   ; ActorTypeNPC
    EndIf
    Acheron.RegisterForActorRescued(Self)   ; so help-up / external rescue clears our hold immediately
    SkyrimNetApi.RegisterDecorator("acheron_state", "SkyrimNet_AcheronIntegration", "GetAcheronState")
    ; Advertise to Baka (and anything else) that the integration is alive, and listen for down requests —
    ; other mods hand us a victim and WE do the defeat + hold, so downing is centralised here.
    StorageUtil.SetIntValue(_player, "SNAcheron.Present", 1)
    RegisterForModEvent("SNBaka_RequestAcheronDown", "OnDownRequest")
    RegisterForModEvent("SNBaka_RequestAcheronRelease", "OnReleaseRequest")
    ; Always listening for the get-up key, downed or not — cheap (pure event, no polling), and simpler
    ; than trying to register/unregister exactly at every down/recover call site across two mods.
    ; OnKeyUp checks live downed state itself, so listening while not downed is a harmless no-op.
    RegisterForKey(iGetUpKey)
    _RegisterHunterPrideOptions()
    ; RegisterForSingleUpdate only ever got its FIRST kick from OnInit(), which fires exactly once
    ; per quest instance, ever — never again after a script update. On any save where this quest was
    ; first initialized before the hold-poll loop existed (or under any older version of this script),
    ; OnUpdate() never ran even once, silently, for the rest of that save's life: no periodic re-cue,
    ; no proximity recovery, no debug trace, nothing — regardless of bDebugLog. _Register() is the one
    ; thing guaranteed to run on EVERY load (via SNAcheron_PlayerAlias.OnPlayerLoadGame), so arm the
    ; poll here too; OnUpdate() re-arms itself every tick afterward, so this only needs to fire once
    ; per load and is a harmless no-op restart if the loop was already running.
    RegisterForSingleUpdate(1.0)
    _Trace("registered rescue hook + decorator + down/release listeners + hold-poll")
EndFunction

; ===================== AcheronNG "Hunter's Pride" native option menu =====================
; AcheronNG has its own on-screen option menu shown when the player activates (vanilla E) a defeated
; actor -- other mods (e.g. OSimpleAssault) register into it via Acheron.AddOption/
; RegisterForHunterPrideSelect rather than building a separate UI. We had a completely separate
; PrismaUI-based path (the lesser power) and never plugged into this native one at all, so pressing E
; on a downed actor never showed any of our actions. This registers the same downed-victim actions
; Baka's own PrismaUI menu offers, so they show up on plain E/activate too.
; Registered here (not in Baka) because Acheron Integration already has a real, intentional hard
; dependency on Acheron.psc (Baka deliberately doesn't, to stay standalone) -- if Baka isn't installed,
; nothing would be listening for the dispatch below, so skip registering dead options entirely.
Function _RegisterHunterPrideOptions()
    If StorageUtil.GetIntValue(_player, "SNBaka.Present", 0) != 1
        Return
    EndIf
    If !Acheron.HasOption("snbaka_hp_escalate")
        Acheron.AddOption("snbaka_hp_escalate",    "Escalate",   "Interface\\Acheron\\SNBaka\\action_icon.swf")
    EndIf
    If !Acheron.HasOption("snbaka_hp_investigate")
        Acheron.AddOption("snbaka_hp_investigate", "Investigate", "Interface\\Acheron\\SNBaka\\action_icon.swf")
    EndIf
    If !Acheron.HasOption("snbaka_hp_inspect")
        Acheron.AddOption("snbaka_hp_inspect",     "Inspect",    "Interface\\Acheron\\SNBaka\\action_icon.swf")
    EndIf
    If !Acheron.HasOption("snbaka_hp_standback")
        Acheron.AddOption("snbaka_hp_standback",   "Stand Back", "Interface\\Acheron\\SNBaka\\action_icon.swf")
    EndIf
    If !Acheron.HasOption("snbaka_hp_helpup")
        Acheron.AddOption("snbaka_hp_helpup",      "Help Up",    "Interface\\Acheron\\SNBaka\\action_icon.swf")
    EndIf
    Acheron.RegisterForHunterPrideSelect(Self)
EndFunction

; Fires when the player picks ANY registered Hunter's Pride option on ANY defeated actor -- not just
; ours, so the ID check below is required (ignore anything that isn't one of our five). We don't call
; Baka's action functions directly (no hard script reference, by design); instead we hand off through
; the same "stash the actor, fire a mod event" pattern used everywhere else in this mod pair. Investigate
; and Inspect require a female target and Escalate/HelpUp have their own eligibility checks -- those are
; enforced inside Baka's own Execute functions exactly as they already are for the PrismaUI menu, not
; duplicated here.
Event OnHunterPrideSelect(int aiOptionID, Actor akTarget)
    If !akTarget
        Return
    EndIf
    String choice = ""
    If aiOptionID == Acheron.GetOptionID("snbaka_hp_escalate")
        choice = "escalate"
    ElseIf aiOptionID == Acheron.GetOptionID("snbaka_hp_investigate")
        choice = "investigate"
    ElseIf aiOptionID == Acheron.GetOptionID("snbaka_hp_inspect")
        choice = "inspect"
    ElseIf aiOptionID == Acheron.GetOptionID("snbaka_hp_standback")
        choice = "standback"
    ElseIf aiOptionID == Acheron.GetOptionID("snbaka_hp_helpup")
        choice = "helpup"
    Else
        Return   ; some other mod's option, not ours
    EndIf
    StorageUtil.SetFormValue(_player, "SNAcheron.HunterPrideTarget", akTarget)
    SendModEvent("SNAcheron_HunterPrideChoice", choice)
    _Trace("Hunter's Pride: " + choice + " selected on " + akTarget)
EndEvent

; Called externally (Downed_SkyrimNet on every combat defeat, the MCM on every open) to self-heal two
; distinct failure modes seen in testing: (1) this quest's "Start Game Enabled" never actually fired, so
; OnInit/_Register never ran at all — Start() catches that; (2) the harder case — it DID start and ran
; fine for a while (one successful recovery observed), then its self-renewing OnUpdate chain silently
; died mid-session. A runtime error partway through a tick can abort before OnUpdate reaches its own
; tail-end RegisterForSingleUpdate call, and nothing else re-arms it until the next OnUpdateGameTime
; (~12 game-minutes away) or save reload. IsRunning() stays TRUE in that case, so a Start()-only check
; would miss it entirely. Re-registering here unconditionally covers both: RegisterForSingleUpdate on an
; already-pending timer just reschedules it, it never stacks duplicate ticks.
Function EnsureAlive()
    If !IsRunning()
        Start()
    EndIf
    _Register()
    RegisterForSingleUpdate(1.0)
EndFunction

; Another mod (Baka) asked us to RELEASE actors it queued — e.g. a downed victim who won a struggle and
; overpowered their attacker. They are fit to continue, so we drop the hold and rescue them out of Acheron.
Event OnReleaseRequest(String eventName, String strArg, Float numArg, Form sender)
    Int cnt = StorageUtil.FormListCount(_player, "SNBaka.AcheronReleaseQueue")
    Int i = 0
    While i < cnt
        Actor a = StorageUtil.FormListGet(_player, "SNBaka.AcheronReleaseQueue", i) as Actor
        If a
            StorageUtil.SetIntValue(a, "SNAcheron.Held", 0)
            If Acheron.IsDefeated(a)
                Acheron.RescueActor(a, true)
            EndIf
            ; OSimpleDefeat (a sibling mod doing the same Acheron+OStim flow) always pairs RescueActor
            ; with an explicit ReleaseActor call — RescueActor is documented as queued/async, ReleaseActor
            ; removes pacify immediately.
            Acheron.ReleaseActor(a)
            ; Same fix as _Recover(): force the actual stand-up, don't rely on RescueActor alone to end
            ; the visual pose and resume AI.
            Debug.SendAnimationEvent(a, "IdleForceDefaultState")
            a.EvaluatePackage()
            SkyrimNetApi.RegisterEvent("acheron_recovered", \
                a.GetDisplayName() + " shakes off the attack and gets back on their feet, ready to keep fighting.", \
                a, None)
            _Trace("released on request (won struggle): " + a)
        EndIf
        i += 1
    EndWhile
    StorageUtil.FormListClear(_player, "SNBaka.AcheronReleaseQueue")
EndEvent

; Another mod (Baka) asked us to defeat + hold one or more actors it queued. WE own the defeat.
Event OnDownRequest(String eventName, String strArg, Float numArg, Form sender)
    If !bEnabled
        Return
    EndIf
    Int cnt = StorageUtil.FormListCount(_player, "SNBaka.AcheronDownQueue")
    Int i = 0
    While i < cnt
        Actor a = StorageUtil.FormListGet(_player, "SNBaka.AcheronDownQueue", i) as Actor
        If a && !a.IsDead() && !_IsCreature(a)
            _DownActor(a)
        EndIf
        i += 1
    EndWhile
    StorageUtil.FormListClear(_player, "SNBaka.AcheronDownQueue")
    RegisterForSingleUpdate(1.0)   ; kick the hold-poll so management starts promptly
EndEvent

; Defeat an actor via Acheron and take ownership of the downed state (hold + first cue).
Function _DownActor(Actor a)
    ; Redowning someone ALREADY held (see OnActorRescued's two premature-rescue paths, which call this
    ; every time Acheron's OWN clock retries and finds a threat still nearby) used to replay the FULL
    ; cue every single time -- re-queuing into Baka's creature-pounce check, re-firing the SkyrimNet
    ; "acheron_downed" narration, re-tracking the aggressor -- even though the victim never actually
    ; got up in between. Confirmed in testing as a player repeatedly "going down" over and over while
    ; a creature loitered nearby. Only replay the full cue on a genuinely FRESH down; a re-assert just
    ; keeps Acheron's own state/timer refreshed (still needed, or its clock tries to rescue again almost
    ; immediately) without repeating everything downstream of it.
    Bool alreadyHeld = StorageUtil.GetIntValue(a, "SNAcheron.Held", 0) == 1
    Acheron.DefeatActor(a)
    StorageUtil.SetIntValue(a, "SNAcheron.Held", 1)
    If alreadyHeld
        _Trace("re-asserted hold on " + a + " (already down -- skipping the down cue replay)")
        Return
    EndIf
    _CueDowned(a)   ; fires the full "you can Escalate / help up / struggle" cue AND starts the check clock
    _Trace("downed on request: " + a)
EndFunction

Event OnUpdateGameTime()
    _Register()
    RegisterForSingleUpdate(10.0)           ; make sure the hold-poll stays armed across loads
    RegisterForSingleUpdateGameTime(0.2)
EndEvent

; Settings live in StorageUtil (player-keyed) so the MCM writes them with no CK property link.
Function _LoadSettings()
    If !_player
        _player = Game.GetPlayer()
    EndIf
    bEnabled             = StorageUtil.GetIntValue(_player,   "SNAcheron.Enabled",      1) == 1
    fCueIntervalSeconds  = StorageUtil.GetFloatValue(_player, "SNAcheron.CueInterval",  30.0)
    fProximityCheckSeconds = StorageUtil.GetFloatValue(_player, "SNAcheron.ProxInterval", 10.0)
    fConfirmSeconds      = StorageUtil.GetFloatValue(_player, "SNAcheron.Confirm",      10.0)
    fNearbyRadius        = StorageUtil.GetFloatValue(_player, "SNAcheron.Radius",       700.0)
    bCreatureHandoff     = StorageUtil.GetIntValue(_player, "SNAcheron.CreatureHandoff", 1) == 1
    fCreatureEngageChance = StorageUtil.GetFloatValue(_player, "SNAcheron.CreatureEngageChance", 50.0)
    fGetUpDifficulty     = StorageUtil.GetFloatValue(_player, "SNAcheron.GetUpDifficulty", 70.0)
    Int newKey = StorageUtil.GetIntValue(_player, "SNAcheron.GetUpKey", 51)
    If newKey != iGetUpKey
        UnregisterForKey(iGetUpKey)
        iGetUpKey = newKey
        RegisterForKey(iGetUpKey)
        _Trace("get-up key rebound to " + iGetUpKey)
    EndIf
EndFunction

; ===================== player self-recovery (hold key -> QTE) =====================

; True if the player is downed by ANY means — Acheron's own hold OR Baka's local ground window OR
; plain vanilla bleedout. Reads Baka's flag directly (no hard dependency, same pattern as
; _IsDownedElsewhere) so this works whether or not Baka Integration is even installed.
Bool Function _PlayerIsDownedAny()
    If !_player
        Return False
    EndIf
    Return StorageUtil.GetIntValue(_player, "SNBaka.OnGround", 0) == 1 \
        || StorageUtil.GetIntValue(_player, "SNAcheron.Held",  0) == 1 \
        || _player.IsBleedingOut()
EndFunction

; Hold the configured key for 3s while downed to attempt a self-recovery struggle QTE. Registered
; unconditionally in _Register() (cheap, event-driven, no polling cost while not downed) — the actual
; "are you even downed" check happens here, at release time, using live state.
Event OnKeyUp(Int KeyCode, Float HoldTime)
    If KeyCode != iGetUpKey
        Return   ; not our key — silent, this fires for every key on the keyboard being registered would be spam, but we only register our own key so this branch should never actually hit
    EndIf
    _Trace("get-up key released: holdTime=" + HoldTime + " (need >= 3.0) qteRunning=" + _bGetUpQTERunning + " inMenu=" + Utility.IsInMenuMode())
    If HoldTime < 3.0 || _bGetUpQTERunning || Utility.IsInMenuMode()
        Return
    EndIf
    Bool onGround = StorageUtil.GetIntValue(_player, "SNBaka.OnGround", 0) == 1
    Bool held     = StorageUtil.GetIntValue(_player, "SNAcheron.Held",  0) == 1
    Bool bleeding = _player.IsBleedingOut()
    _Trace("get-up key: downed-state check — SNBaka.OnGround=" + onGround + " SNAcheron.Held=" + held + " IsBleedingOut=" + bleeding)
    If !onGround && !held && !bleeding
        _Trace("get-up key: not currently downed by any known means — ignoring")
        Return
    EndIf
    ; Deliberately NOT gated on SNBaka.Locked, and deliberately NOT gated on _NearbyThreat either
    ; (unlike Acheron's own passive auto-release, which DOES redown if someone able is still around --
    ; see OnActorRescued): this key is the player's own wildcard escape valve, a skill check they can
    ; always attempt regardless of narrative state or who's nearby. Winning the QTE means getting up,
    ; full stop -- explicit spec: it's the one deliberate way past "nobody recovers with a threat
    ; around", not something a slow-to-resolve scene OR a lingering threat should be able to withhold.
    _Trace("get-up key: all checks passed — starting QTE")
    _RunGetUpQTE()
EndEvent

Event OnGetUpQTEEnd(string asEventName, string asStringArg, float afNumArg, form akSender)
    _bGetUpQTEWon      = afNumArg > 0
    _bGetUpQTEComplete = True
EndEvent

; Runs the same context-free struggle minigame used everywhere else in this mod family (Flash Games —
; Struggling QTE), with proper animation on all three outcomes instead of a bare minigame call:
;   - during: the victim-side pose from the Sabrecat creature struggle (Babo_SabrecatQTE_S01_A01) —
;     the actor is down on the ground fighting to get up, which fits holding a key to stand back up far
;     better than the choke/escalate-resist pose used before. Played solo, no attacker needed.
;   - win: a real stand-up transition (reusing the DownPose -> get-up mapping already used by _Recover)
;     before freeing them, covering BOTH an Acheron hold (_Recover) and a Baka local ground window (asks
;     Baka to _ForceRecover itself via mod event, since we can't reach its instance fields directly).
;   - lose: reverts to the stored down pose and fires a distinct failure cue.
;   - interrupted (something else grabs the player mid-QTE, e.g. SNBaka.Locked flips to 1): force-closes
;     the QTE menu and drops out silently — no cue, they're just still down, per spec.
Function _RunGetUpQTE()
    _bGetUpQTERunning  = True
    _bGetUpQTEComplete = False
    _bGetUpQTEWon      = False
    Debug.SendAnimationEvent(_player, "Babo_SabrecatQTE_S01_A01")
    RegisterForModEvent("AEL_GameEnd", "OnGetUpQTEEnd")
    Bool started = AELStruggle.MakeGame(fGetUpDifficulty)
    If !started
        UnregisterForModEvent("AEL_GameEnd")
        _bGetUpQTERunning = False
        _RestoreDownPoseAnim()
        Return
    EndIf
    _Trace("get-up QTE started for player")
    Float elapsed = 0.0
    Bool interrupted = False
    While !_bGetUpQTEComplete && elapsed < 30.0 && !interrupted
        Utility.Wait(0.1)
        elapsed += 0.1
        If StorageUtil.GetIntValue(_player, "SNBaka.Locked", 0) == 1
            interrupted = True
        EndIf
    EndWhile
    UnregisterForModEvent("AEL_GameEnd")
    _bGetUpQTERunning = False
    If interrupted
        SPE_Interface.CloseCustomMenu()
        _RestoreDownPoseAnim()
        _Trace("get-up QTE interrupted by another interaction — dropped silently")
        Return
    EndIf
    If !_PlayerIsDownedAny()
        Return   ; recovered some other way (HelpUp/Release/timeout) while the QTE was running
    EndIf
    If _bGetUpQTEWon
        _Trace("get-up QTE won by player")
        String downPose  = StorageUtil.GetStringValue(_player, "SNBaka.DownPose", "")
        String getUpAnim = ""
        If downPose == "Babo_DefeatTraumaLie"
            getUpAnim = "Babo_DefeatTraumaStand"
        Else
            getUpAnim = "staggerStart"   ; generic fallback — same event Baka's own "Stand Back" uses
        EndIf
        Debug.SendAnimationEvent(_player, getUpAnim)
        Utility.Wait(1.0)
        _Recover(_player)   ; no-op if the player wasn't Acheron-held
        ; Ask Baka to force-recover too, in case it's the one holding the player locally — harmless
        ; no-op if Baka isn't installed or wasn't the one holding them (nobody's listening either way).
        StorageUtil.FormListAdd(_player, "SNAcheron.ForceRecoverQueue", _player)
        SendModEvent("SNAcheron_RequestForceRecover")
    Else
        _Trace("get-up QTE failed for player")
        _RestoreDownPoseAnim()
        SkyrimNetApi.RegisterEvent("acheron_getup_failed", \
            _player.GetDisplayName() + " strains against the pain and tries to stand, but collapses back down, still too weak to break free.", \
            _player, None)
    EndIf
EndFunction

; Undoes the temporary choke/struggle pose by re-asserting whatever down pose Baka had already picked
; for this actor (no-op if none stored — e.g. a pure Acheron-native hold with no Baka pose at all).
Function _RestoreDownPoseAnim()
    String downPose = StorageUtil.GetStringValue(_player, "SNBaka.DownPose", "")
    If downPose != ""
        Debug.SendAnimationEvent(_player, downPose)
    EndIf
EndFunction

; ===================== Acheron rescue hook =====================

Event OnActorRescued(Actor akVictim)
    If !akVictim
        Return
    EndIf
    ; AcheronNG fires this on ITS OWN schedule (its own internal defeat-duration clock), independent of
    ; anything Baka is doing with this victim. If Baka still considers them a captive (SNBaka.Captive==1
    ; -- set after an escalation scene or a Capture, cleared by Release/HelpUp/a genuine struggle-escape,
    ; see _ForceRecover/_OnVictimWon), this rescue is premature: nothing in OUR narrative actually ended
    ; the captivity. Redown them immediately so AcheronNG's own clock can't silently cut a captive loose
    ; mid-scene-aftermath; Release/HelpUp/escaping remain the only real ways out.
    If StorageUtil.GetIntValue(akVictim, "SNBaka.Captive", 0) == 1
        _Trace("rescue for " + akVictim + " was premature (still SNBaka.Captive) -- redowning")
        _DownActor(akVictim)
        Return
    EndIf
    ; Confirmed real gap from testing: a follower adopted via _ScanForUntrackedBleedout (never flagged
    ; SNBaka.Captive -- that's only set by Baka's own escalation/capture flow) got rescued by Acheron's
    ; own native clock while a live creature stood right next to her. Our own witness check (_NearbyThreat,
    ; the same one _TickActor's proximity-recovery uses) never got a say, because this native rescue fires
    ; on Acheron's own schedule and doesn't ask us first. Apply the same rule here so it doesn't matter
    ; which of the two clocks (ours or Acheron's own) fires first.
    If _NearbyThreat(akVictim, fNearbyRadius)
        _Trace("rescue for " + akVictim + " was premature (someone able still nearby) -- redowning")
        _DownActor(akVictim)
        Return
    EndIf
    StorageUtil.SetIntValue(akVictim, "SNAcheron.Held", 0)
    _Trace("released " + akVictim)
EndEvent

; ===================== persistent hold-poll =====================

Event OnUpdate()
    _LoadSettings()
    Float now = Utility.GetCurrentRealTime()
    Bool anyHeld = False

    If bEnabled
        _ScanForUntrackedBleedout()
        ; Player can be held too (GetDefeated may not list them).
        If _player && Acheron.IsDefeated(_player) && StorageUtil.GetIntValue(_player, "SNAcheron.Held", 0) == 1
            anyHeld = True
            _TickActor(_player, now)
        EndIf
        Actor[] downed = Acheron.GetDefeated(true)
        Int i = 0
        While i < downed.Length
            Actor a = downed[i]
            If a && a != _player && !a.IsDead() && !_IsCreature(a) && StorageUtil.GetIntValue(a, "SNAcheron.Held", 0) == 1
                anyHeld = True
                _TickActor(a, now)
            EndIf
            i += 1
        EndWhile
    EndIf

    ; Fast cadence while managing someone; otherwise still poll at fBleedoutScanSeconds so a fresh
    ; vanilla bleedout (nobody else currently tracked) gets picked up by _ScanForUntrackedBleedout
    ; promptly instead of sitting unnoticed for up to the old 15s idle interval.
    If anyHeld
        RegisterForSingleUpdate(5.0)
    Else
        RegisterForSingleUpdate(fBleedoutScanSeconds)
    EndIf
EndEvent

; Vanilla bleedout (e.g. an essential follower hitting 0 HP in plain combat, via SeverActions or any
; other mod entirely) is a completely different mechanism from Acheron's own defeat-instead-of-death
; consequence or Baka's QTE-defeat flow — neither of which ever runs for it. _IsDownedElsewhere/
; _IsDownedAny already treat IsBleedingOut() as downed, but nothing was actually watching for a FRESH
; one to kick the down-cue/creature-pounce pipeline off in the first place — it only ever fired
; reactively from our own two entry points. Sweep the player's cell each tick for anyone bleeding out
; that neither mod already knows about, and hand them to Acheron itself (DefeatActor) instead of tracking
; them in a separate parallel list -- used to just set SNAcheron.Held directly and keep a standalone
; "AdoptedHeld" formlist, which meant a second, easy-to-miss code path (this whole class of actor was
; invisible to Acheron.GetDefeated(), which is exactly how one slipped past the OnActorRescued witness
; check before that fix). Folding them into real Acheron-defeated state means the SAME tick/rescue/
; witness-check logic that already covers everyone else covers them too, automatically, nothing extra
; to maintain.
Function _ScanForUntrackedBleedout()
    If !_player
        Return
    EndIf
    Cell c = _player.GetParentCell()
    If !c
        Return
    EndIf
    Int n = c.GetNumRefs(62)   ; 62 = kCharacter
    Int i = 0
    While i < n
        Actor a = c.GetNthRef(i, 62) as Actor
        If a && a != _player && !a.IsDead() && !_IsCreature(a) && a.IsBleedingOut() \
                && StorageUtil.GetIntValue(a, "SNAcheron.Held",  0) != 1 \
                && StorageUtil.GetIntValue(a, "SNBaka.OnGround", 0) != 1 \
                && StorageUtil.GetIntValue(a, "SNBaka.Locked",   0) != 1
            _Trace(a + " found bleeding out, untracked by either mod (e.g. a follower downed in plain combat) — adopting into Acheron")
            Acheron.DefeatActor(a)
            StorageUtil.SetIntValue(a, "SNAcheron.Held", 1)
            _CueDowned(a)
        EndIf
        i += 1
    EndWhile
EndFunction

; Recovery model, per held actor — two independent clocks:
;   • Every fProximityCheckSeconds (~10s): check proximity.
;       - someone near  -> cancel any pending recovery, stay down.
;       - nobody near, first time noticing -> start a confirm timer.
;       - nobody near, confirm timer already running for fConfirmSeconds (~10s) -> get up, freed.
;   • Every fCueIntervalSeconds (~30s, separate clock): send a SHORT "still down" reminder. Purely
;     narrative — never gates recovery, never resets the proximity/confirm timers above.
Function _TickActor(Actor a, Float now)
    ; Player-only self-recovery QTE in progress — defer entirely. Confirmed bug from testing: without
    ; this, the independent proximity/confirm timer kept running concurrently and could recover the
    ; player mid-QTE, before it even resolved (the timer just happened to finish first). Same "pause
    ; the check clock" treatment as the Baka-lock defer right below.
    If a == _player && _bGetUpQTERunning
        StorageUtil.SetFloatValue(a, "SNAcheron.LastCheckRT",  now)
        StorageUtil.SetFloatValue(a, "SNAcheron.ClearSinceRT", 0.0)
        Return
    EndIf
    ; Baka owns them while locked in one of its scenes/animations — defer. This INCLUDES the sex scene
    ; started by Escalate: SNBaka.Locked stays 1 through the whole SexLab/OStim scene, and calm/hold
    ; must persist through it (we never rescue/un-hold a victim mid-sex). Safety: if a lock somehow
    ; sticks (Baka scene aborted without clearing it), don't wedge them down forever — after 20 minutes
    ; of continuous lock we ignore it so recovery can still fire. That's well past any real scene length,
    ; so it only ever catches a genuinely abandoned lock, not an in-progress one.
    If StorageUtil.GetIntValue(a, "SNBaka.Locked", 0) == 1
        Float lockSeen = StorageUtil.GetFloatValue(a, "SNAcheron.LockSeenRT", 0.0)
        If lockSeen == 0.0
            StorageUtil.SetFloatValue(a, "SNAcheron.LockSeenRT", now)
            lockSeen = now
            _Trace("deferring to Baka lock on " + a + " (SNBaka.Locked=1) — poll paused until unlocked or 1200s")
        EndIf
        If (now - lockSeen) < 1200.0
            StorageUtil.SetFloatValue(a, "SNAcheron.LastCheckRT",  now)   ; pause the check clock
            StorageUtil.SetFloatValue(a, "SNAcheron.ClearSinceRT", 0.0)   ; and any pending recovery
            Return
        EndIf
        _Trace("stuck lock on " + a + " ignored after " + (now - lockSeen) + "s — allowing recovery")
    Else
        StorageUtil.SetFloatValue(a, "SNAcheron.LockSeenRT", 0.0)
    EndIf

    ; --- Proximity/recovery check: own fast cadence, independent of the narrative cue below. ---
    Float lastProx     = StorageUtil.GetFloatValue(a, "SNAcheron.LastProxRT",   0.0)
    Float pendingSince = StorageUtil.GetFloatValue(a, "SNAcheron.ClearSinceRT", 0.0)
    If (now - lastProx) >= fProximityCheckSeconds
        StorageUtil.SetFloatValue(a, "SNAcheron.LastProxRT", now)
        ; A creature blocks recovery exactly like a humanoid now — it's a real threat too (it can maul
        ; or pounce), not something to silently ignore. NPCs and the player share this one check, no
        ; special-casing by actor type. Pure Yamete Redux style: GetDistance() against the ONE known
        ; reference (_NearbyThreat), no scanning at all — an unrelated bystander that isn't the tracked
        ; threat is an accepted blind spot of going this simple, same as it would be for a humanoid.
        Actor threat = _NearbyThreat(a, fNearbyRadius)
        If threat && _IsCreature(threat)
            StorageUtil.SetFloatValue(a, "SNAcheron.ClearSinceRT", 0.0)
            ; Roll every cycle the creature is here — no separate "confirm nobody" delay first, since
            ; that delay only ever existed because creatures used to be invisible to the check above.
            If !bCreatureHandoff
                _Trace(a + " tracked threat " + threat + " is a creature — bCreatureHandoff is OFF, skipping engagement roll")
            ElseIf StorageUtil.GetIntValue(_player, "SNBaka.Present", 0) != 1
                ; Nobody's listening for SNBaka_TryCreatureOnDowned — Baka isn't installed.
                _Trace(a + " tracked threat " + threat + " is a creature — Baka not present, skipping engagement roll")
            Else
                Int roll = Utility.RandomInt(1, 100)
                If roll <= fCreatureEngageChance
                    StorageUtil.FormListAdd(_player, "SNBaka.CreaturePounceQueue", a)
                    SendModEvent("SNBaka_TryCreatureOnDowned", "loop")
                    _Trace(a + " tracked threat " + threat + " is a creature — engagement roll " + roll + " <= " + fCreatureEngageChance + ", giving Baka's creature pipeline a shot")
                Else
                    _Trace(a + " tracked threat " + threat + " is a creature — engagement roll " + roll + " > " + fCreatureEngageChance + ", no hand-off attempt this cycle")
                EndIf
            EndIf
        ElseIf threat
            StorageUtil.SetFloatValue(a, "SNAcheron.ClearSinceRT", 0.0)
        ElseIf pendingSince == 0.0
            StorageUtil.SetFloatValue(a, "SNAcheron.ClearSinceRT", now)
            _Trace(a + " nobody near at check — confirming in " + fConfirmSeconds + "s")
        ElseIf (now - pendingSince) >= fConfirmSeconds
            _Trace(a + " recovering now — nothing tracked has been near through the full check+confirm window")
            _Recover(a)
            Return   ; freed — no need to also fire the reminder below
        EndIf
    EndIf

    ; --- Narrative "still downed" reminder: slower cadence, purely informational. ---
    Float lastCheck = StorageUtil.GetFloatValue(a, "SNAcheron.LastCheckRT", 0.0)
    If (now - lastCheck) >= fCueIntervalSeconds
        StorageUtil.SetFloatValue(a, "SNAcheron.LastCheckRT", now)
        _CueStillDowned(a)
    EndIf
EndFunction

; Get a held actor up and out of Acheron.
Function _Recover(Actor a)
    StorageUtil.SetIntValue(a,   "SNAcheron.Held",        0)
    StorageUtil.SetFloatValue(a, "SNAcheron.ClearSinceRT", 0.0)
    StorageUtil.SetFloatValue(a, "SNAcheron.LastCheckRT",  0.0)
    ; The victim is actually being freed now — if Baka pacified the tracked aggressor for an escalation
    ; scene (held pacified on purpose since _EscalationCleanup, so it wouldn't re-engage the still-
    ; subdued victim), restore its aggression here. No hard Baka reference needed: same shared
    ; StorageUtil keys Baka's own _PacifyActor(ak, False) uses, so this works even with Baka installed
    ; but Acheron owning the actual recovery (e.g. the nobody-around timeout).
    Actor trackedThreat = StorageUtil.GetFormValue(a, "SNBaka.GroundWindowAggressor") as Actor
    If trackedThreat && StorageUtil.GetIntValue(trackedThreat, "SNBaka.Pacified", 0) == 1
        trackedThreat.SetActorValue("Aggression", StorageUtil.GetFloatValue(trackedThreat, "SNBaka.OrigAggr", 1.0))
        StorageUtil.SetIntValue(trackedThreat, "SNBaka.Pacified", 0)
    EndIf
    StorageUtil.SetFormValue(a,  "SNBaka.GroundWindowAggressor", None)
    Acheron.RescueActor(a, true)
    ; OSimpleDefeat (a sibling mod doing the same Acheron+OStim flow) always pairs RescueActor with an
    ; explicit ReleaseActor call — RescueActor is documented as queued/async, ReleaseActor removes pacify
    ; immediately, so this closes the gap while the queued rescue task hasn't run yet.
    Acheron.ReleaseActor(a)
    ; Only clear our forced-Essential flag (if we set one) AFTER Acheron's own rescue has already
    ; restored them to a safe state — clearing it first, while still at defeat-low health, could let
    ; them actually die the instant the protection lifts.
    _ForceEssentialForDown(a, False)
    ; Play a stand-up transition — matching clip if Baka put them in a known down pose (SNBaka.DownPose,
    ; shared StorageUtil key, no hard Baka reference needed), otherwise "staggerStart" (the same generic
    ; get-up event Baka's own "Stand Back" outcome uses). A pure Acheron-native combat defeat never gets
    ; a Baka down pose set at all — that used to mean this whole step was skipped, which is why recovery
    ; after a plain combat defeat had no animation. Now it always plays something.
    String downPose  = StorageUtil.GetStringValue(a, "SNBaka.DownPose", "")
    String getUpAnim = "staggerStart"
    If downPose == "Babo_DefeatTraumaLie"
        getUpAnim = "Babo_DefeatTraumaStand"
    EndIf
    Debug.SendAnimationEvent(a, getUpAnim)
    Utility.Wait(1.0)
    StorageUtil.SetStringValue(a, "SNBaka.DownPose", "")
    ; Force the actual stand-up, same as every OTHER recovery path in Baka/Acheron does (_ForceRecover,
    ; Baka's own _Recover, _CleanupPair, _EscalationCleanup all pair RescueActor/ClearAcheronHold with
    ; this) — this was the one path that relied on RescueActor alone to end the visual pose and resume
    ; AI. If that native call doesn't reliably force the animation graph out of its current down pose,
    ; the actor stays looking exactly as downed as before even though Held is now correctly cleared.
    Debug.SendAnimationEvent(a, "IdleForceDefaultState")
    a.EvaluatePackage()
    SkyrimNetApi.RegisterEvent("acheron_recovered", \
        a.GetDisplayName() + " comes to and struggles back to their feet.", a, None)
    _Trace("recovered (nobody near through confirm): " + a)
EndFunction

; Shared "X is down[, beaten by Y]" text — Global so Downed_SkyrimNet (the combat-defeat entry point)
; can call it too instead of carrying its own copy that has to be kept in sync by hand. GetCombatTarget()
; can be None (victim's no longer flagged in combat by the time a later reminder fires), so the attacker
; clause is left out rather than rendering an empty name.
; Deliberately just the bare fact, no action list: this is the RegisterEvent "content" arg, which
; SkyrimNet displays as its own narrator line independent of whatever trigger YAML also matches the
; eventType. acheron_downed.yaml's own content template already names the actions (PinHelpless,
; ChokeHelpless, HelpUp, Release) plus the talk/demand framing — repeating that list here just produced
; two different-looking lines for the same moment (confirmed from a screenshot of doubled narrator text).
String Function _DownedMsg(Actor a) Global
    Actor atk = a.GetCombatTarget()
    String msg = a.GetDisplayName() + " is down"
    If atk
        msg += ", beaten by " + atk.GetDisplayName()
    EndIf
    Return msg
EndFunction

; SHORT periodic reminder (every fCueIntervalSeconds, ~30s) that keeps the downed actor in the LLM's
; awareness. The concrete follow-up actions were already spelled out in the first cue (_CueDowned) and
; are surfaced by the get_baka_state decorator; this just keeps them present without a wall of text.
Function _CueStillDowned(Actor a)
    SkyrimNetApi.RegisterEvent("acheron_downed", _DownedMsg(a), a.GetCombatTarget(), a)
EndFunction

; ===================== helpers =====================

; Creatures (no ActorTypeNPC keyword) are aggressors, never held. If the keyword failed to resolve we
; err on the side of "humanoid" so we don't silently stop holding everyone.
Bool Function _IsCreature(Actor a)
    If _kwNPC
        Return !a.HasKeyword(_kwNPC)
    EndIf
    Return False
EndFunction

; Mirrors SkyrimNet_BakaIntegration._IsDownedAny without requiring Baka to be installed — same flags,
; read directly since they're plain StorageUtil keys, not a hard script dependency (this bridge's own
; header says "Baka NOT required"). Without this, an actor downed via Baka's own ground-window (e.g. a
; QTE-defeated player, which never delegates to Acheron) wasn't recognised as "downed" here at all, so
; they could incorrectly count as a live witness blocking someone else's recovery.
Bool Function _IsDownedElsewhere(Actor a) Global
    Return StorageUtil.GetIntValue(a, "SNBaka.OnGround", 0) == 1 \
        || StorageUtil.GetIntValue(a, "SNAcheron.Held",  0) == 1 \
        || Acheron.IsDefeated(a) \
        || a.IsBleedingOut()
EndFunction

; The tracked reference for whoever/whatever downed this actor (SNBaka.GroundWindowAggressor — shared
; with Baka, set at down-time by Downed_SkyrimNet/_CueDowned/Baka's own ground window, cleared on
; recovery), if it's still alive, not downed itself, and within radius — else fall back to a real scan.
; Deliberately NOT hostility-gated: this answers "is anyone able around to notice", not "is anyone
; attacking". A non-aggressive farmer standing right there is still a witness — recovering as though
; the subject were alone would be wrong. A creature counts exactly the same as a humanoid (see
; _TickActor) — no type exclusion. Only dead or already-downed actors don't count.
Actor Function _NearbyThreat(Actor akSubject, Float radius)
    Actor threat = StorageUtil.GetFormValue(akSubject, "SNBaka.GroundWindowAggressor") as Actor
    If threat && threat != akSubject && !threat.IsDead() && !_IsDownedElsewhere(threat) && akSubject.GetDistance(threat) < radius
        Return threat
    EndIf
    ; Tracked reference missing/stale/out of range is NOT proof nobody's around -- confirmed bug from
    ; testing: the player got auto-recovered mid-fight, standing right next to a live bandit, because
    ; the aggressor never got tracked correctly (or had drifted off, or died and someone else took over
    ; the fight). Fall back to the same cell-scan technique _ScanForUntrackedBleedout already uses
    ; instead of trusting a single reference to mean "safe".
    Return _ScanNearbyThreat(akSubject, radius)
EndFunction

Actor Function _ScanNearbyThreat(Actor akSubject, Float radius) Global
    Cell c = akSubject.GetParentCell()
    If c
        Int n = c.GetNumRefs(62)   ; 62 = kCharacter
        Int i = 0
        While i < n
            Actor a = c.GetNthRef(i, 62) as Actor
            If a && a != akSubject && !a.IsDead() && !_IsDownedElsewhere(a) && akSubject.GetDistance(a) < radius
                Return a   ; able and present is enough -- hostility isn't the question here
            EndIf
            i += 1
        EndWhile
    EndIf
    ; Confirmed real gap from testing: a downed actor got auto-recovered with 3 falmers actually standing
    ; nearby -- same-cell-only sweep is blind to anyone in an adjacent linked cell, and falmer dens (like
    ; most interior dungeon complexes) are almost always split across multiple cells. Baka's own
    ; _TryCreatureEscalateOnDowned already solves this exact blind spot with the same native query; mirror
    ; it here instead of trusting the same-cell sweep alone to mean "nobody's around".
    Actor crossCell = Game.FindClosestActorFromRef(akSubject, radius)
    If crossCell && crossCell != akSubject && !crossCell.IsDead() && !_IsDownedElsewhere(crossCell)
        Return crossCell
    EndIf
    Return None
EndFunction

; Borrowed from the Surrender mod's own proven technique (DBSurrenderActive.psc), same shared
; SNBaka.EssentialForcedByUs key Baka's own copy of this uses — whichever mod's _Recover actually runs
; is the one that clears it, regardless of which mod applied it. Confirmed real gap otherwise: nothing
; stopped a downed/held victim from just dying to a stray follow-up hit while helpless.
Function _ForceEssentialForDown(Actor ak, Bool abForce)
    If !ak
        Return
    EndIf
    ActorBase bse = ak.GetActorBase()
    If !bse
        Return
    EndIf
    If abForce
        If !bse.IsEssential() && !bse.IsProtected()
            bse.SetEssential(True)
            StorageUtil.SetIntValue(ak, "SNBaka.EssentialForcedByUs", 1)
        EndIf
    ElseIf StorageUtil.GetIntValue(ak, "SNBaka.EssentialForcedByUs", 0) == 1
        bse.SetEssential(False)
        StorageUtil.SetIntValue(ak, "SNBaka.EssentialForcedByUs", 0)
    EndIf
EndFunction

Function _CueDowned(Actor a)
    ; Start both clocks here so the first proximity check waits fProximityCheckSeconds and the first
    ; reminder waits fCueIntervalSeconds, rather than firing on the very next poll tick (an unset
    ; timestamp defaults to 0.0, which always looks overdue).
    Float now = Utility.GetCurrentRealTime()
    StorageUtil.SetFloatValue(a, "SNAcheron.LastCheckRT",  now)
    StorageUtil.SetFloatValue(a, "SNAcheron.LastProxRT",   now)
    StorageUtil.SetFloatValue(a, "SNAcheron.ClearSinceRT", 0.0)
    ; Track whoever/whatever downed them — same shared key Baka's own ground window sets for its
    ; aggressor (SNBaka.GroundWindowAggressor). Lets the proximity/creature checks below do a plain
    ; GetDistance() against one known reference instead of scanning (Yamete Redux's approach).
    ; PREFER the already-tracked reference over a fresh GetCombatTarget() call: for the player, that's
    ; SNAcheron_PlayerAlias's OnHit hook — an actual confirmed hit, ground truth — which is more
    ; trustworthy than GetCombatTarget()'s AI-internal targeting state. Only fall back to
    ; GetCombatTarget() when nothing's tracked yet (the normal case for NPC victims, who have no hit
    ; hook), the tracked actor died, or the tracked hit is stale (60s+ old — an ancient, unrelated
    ; scuffle shouldn't outrank a fresh combat target if one's actually available).
    Actor atk = StorageUtil.GetFormValue(a, "SNBaka.GroundWindowAggressor") as Actor
    Float lastHit = StorageUtil.GetFloatValue(a, "SNBaka.LastHitRT", 0.0)
    Bool trackedFresh = atk && !atk.IsDead() && (now - lastHit) < 60.0
    If !trackedFresh
        Actor freshAtk = a.GetCombatTarget()
        If freshAtk
            atk = freshAtk
            StorageUtil.SetFormValue(a, "SNBaka.GroundWindowAggressor", atk)
        EndIf
    EndIf
    ; Vanilla Activate (E) refuses to prompt on any actor still flagged IsInCombat() —
    ; an actor downed BY combat is still flagged that way the instant they hit the ground,
    ; which silently blocks the Hunter's Pride perk fragment from ever firing. Must run
    ; after the GetCombatTarget() capture above (StopCombat clears it, so aggressor tracking
    ; would lose the reference if this ran first).
    If a.IsInCombat()
        _Trace(a + " is IsInCombat()=True at down-time, calling StopCombat()")
        a.StopCombat()
        _Trace(a + " after StopCombat(): IsInCombat()=" + a.IsInCombat())
    Else
        _Trace(a + " already IsInCombat()=False at down-time, no StopCombat needed")
    EndIf
    _ForceEssentialForDown(a, True)
    ; Give a nearby beast (Baka's creature-pounce logic — creatures have no LLM brain to pick actions
    ; themselves) the chance to act on this fresh down. Queued (not a hardcoded PlayerRef) so this works
    ; for NPC victims too, matching the SNBaka.AcheronDownQueue pattern Baka itself uses.
    If _player
        StorageUtil.FormListAdd(_player, "SNBaka.CreaturePounceQueue", a)
        SendModEvent("SNBaka_TryCreatureOnDowned")
    EndIf
    ; Name the concrete follow-up ACTIONS so the LLM actually picks one instead of just narrating. Kept
    ; to just the action names (no prose) — Escalate is deliberately NOT offered here: it only becomes an
    ; option once PinHelpless/ChokeHelpless resolves in the aggressor's favor (Baka's own follow-up cue).
    SkyrimNetApi.RegisterEvent("acheron_downed", _DownedMsg(a), atk, a)
EndFunction

; SkyrimNet decorator: exposes Acheron defeat state so the LLM knows the actor is helpless.
String Function GetAcheronState(Actor akActor) Global
    If !akActor
        Return "{}"
    EndIf
    String d = "false"
    If Acheron.IsDefeated(akActor)
        d = "true"
    EndIf
    Return "{\"defeated_and_helpless\":" + d + "}"
EndFunction

; ponytail: hardcoded on, no MCM toggle — the toggle was a source of confusion (two similarly-named
; Acheron MCM pages, easy to flip the wrong one) and every test session this far showed zero trace
; output despite being told it was enabled. Always-on removes that variable entirely.
Function _Trace(String s)
    Debug.Trace("[SNAcheron] " + s)
EndFunction
