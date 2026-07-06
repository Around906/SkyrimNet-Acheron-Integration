Scriptname Downed_SkyrimNet extends Quest
; ============================================================================================
; ACHERON CONSEQUENCE WORKER  (the "plugin" entry point)
; ============================================================================================
; Acheron STARTS this quest when OUR consequence is SELECTED for a defeat — see the YAMLs in
; SKSE/Acheron/Consequences/*/DownedSkyrimNet.yaml (Teleport:false). Being a real, registered Acheron
; consequence (chosen by Acheron's own priority/weight) is what makes us a proper plugin that COEXISTS
; with YameteKudasai and any other Acheron mod — instead of globally suppressing consequences.
;
; We do the light part here (mark the victim held + fire the first cue) and hand the ongoing hold /
; recovery / repeat cues to the persistent bridge (SkyrimNet_AcheronIntegration), which polls for held
; actors. Then we STOP so Acheron can select us again on the next defeat.
;
; CK WIRING: Quest = Start Game Disabled ON, Run Once OFF. Start-up stage fragment = one line:
;     (GetOwningQuest() as Downed_SkyrimNet).RunConsequence()

Function RunConsequence()
    ; The bridge's own master switch (OnUpdate/OnDownRequest both gate on this) — this entry point was
    ; the one path that DIDN'T check it: with the toggle off, a combat-defeated actor still got marked
    ; held and cued here, then was never managed again (OnUpdate's poll skips everyone while disabled),
    ; so they'd stay "down" forever with no reminder and no recovery. Bail out before taking ownership.
    If StorageUtil.GetIntValue(Game.GetPlayer(), "SNAcheron.Enabled", 1) != 1
        Stop()
        Return
    EndIf
    Actor v = _ResolveVictim()
    ; Defensive: Acheron's own defeat-instead-of-death interception can race an ACTUAL death (confirmed
    ; in logs — a third-party death-tracker fired "Detected death" the same instant Acheron selected us).
    ; If the victim is genuinely dead by the time we get here, every call below (GetDisplayName, etc.)
    ; throws "Mismatched types" errors against a torn-down actor reference. Bail out clean instead.
    If !v || v.IsDead() || v.IsDisabled()
        Stop()
        Return
    EndIf
    ; Safety net for the confirmed bug where the persistent bridge quest (SkyrimNet_AcheronIntegration)
    ; sometimes goes dark — either never starting at all, or starting fine and dying silently partway
    ; through a session (one successful recovery observed, then nothing). Without it alive, nobody held
    ; here ever gets a recovery check — they stay down forever. EnsureAlive() re-arms its poll loop
    ; unconditionally, which is a harmless no-op if it's already ticking. FormID verified directly from
    ; the compiled plugin (QUST record for EDID "SNAcheron_Quest"), not guessed — matches the FEE66800
    ; runtime id seen in logs and the QF_SNAcheron_Quest_02000800 fragment.
    SkyrimNet_AcheronIntegration bridge = Game.GetFormFromFile(0x000800, "SkyrimNet_AcheronIntegration.esp") as SkyrimNet_AcheronIntegration
    If bridge
        bridge.EnsureAlive()
    EndIf
    Float now = Utility.GetCurrentRealTime()
    ; Hand this victim to the persistent bridge: it owns hold / recover / repeat "X is downed" cues.
    ; Both clocks need seeding here (LastProxRT too, not just LastCheckRT) or the bridge's very first
    ; proximity check fires on its next poll tick instead of waiting fProximityCheckSeconds.
    StorageUtil.SetIntValue(v,   "SNAcheron.Held",         1)
    StorageUtil.SetFloatValue(v, "SNAcheron.LastCheckRT",  now)
    StorageUtil.SetFloatValue(v, "SNAcheron.LastProxRT",   now)
    StorageUtil.SetFloatValue(v, "SNAcheron.ClearSinceRT", 0.0)
    ; Track whoever/whatever downed them — same key Baka's own ground window uses for its aggressor
    ; (SNBaka.GroundWindowAggressor). Reused here (not a new key) so _NearbyThreat/
    ; _TryCreatureEscalateOnDowned can do a plain GetDistance() against one known reference instead of
    ; scanning — same technique Yamete Redux uses via its alias roster.
    ; PREFER the already-tracked reference (for the player, SNAcheron_PlayerAlias's OnHit hook — an
    ; actual confirmed hit) over a fresh GetCombatTarget() call, which only reflects AI-internal
    ; targeting state. Only fall back to GetCombatTarget() when nothing's tracked yet (the normal case
    ; for NPC victims), the tracked actor died, or the tracked hit is stale (60s+ old).
    Actor atk = StorageUtil.GetFormValue(v, "SNBaka.GroundWindowAggressor") as Actor
    Float lastHit = StorageUtil.GetFloatValue(v, "SNBaka.LastHitRT", 0.0)
    Bool trackedFresh = atk && !atk.IsDead() && (now - lastHit) < 60.0
    If !trackedFresh
        Actor freshAtk = v.GetCombatTarget()
        If freshAtk
            atk = freshAtk
            StorageUtil.SetFormValue(v, "SNBaka.GroundWindowAggressor", atk)
        EndIf
    EndIf
    ; Borrowed from the Surrender mod's own proven technique: force Essential for the duration of the
    ; hold so a stray follow-up hit while helpless doesn't actually kill them. Reuses the bridge's own
    ; copy of this (same shared SNBaka.EssentialForcedByUs key its _Recover already knows how to clear).
    If bridge
        bridge._ForceEssentialForDown(v, True)
    EndIf
    ; Give a nearby beast (Baka's creature-pounce logic) the chance to act on this fresh combat-defeat
    ; down too — not just the Baka-QTE-delegated path handled by the bridge's own _CueDowned.
    Actor pl = Game.GetPlayer()
    If pl
        StorageUtil.FormListAdd(pl, "SNBaka.CreaturePounceQueue", v)
        SendModEvent("SNBaka_TryCreatureOnDowned")
    EndIf
    ; Fire the first "X is downed" cue immediately, naming the concrete follow-up ACTIONS. Reuses the
    ; SAME Global helper as SkyrimNet_AcheronIntegration._CueDowned (the Baka-delegated entry point) so
    ; the two entry points can never drift apart in wording.
    SkyrimNetApi.RegisterEvent("acheron_downed", SkyrimNet_AcheronIntegration._DownedMsg(v), atk, v)
    ; A start-disabled consequence quest must END STOPPED so Acheron can select us again next time.
    Stop()
EndFunction

; Acheron doesn't pass the victim to the fragment, so resolve it: the player if they're the one down,
; else the nearest freshly-defeated actor we aren't already holding.
Actor Function _ResolveVictim()
    Actor p = Game.GetPlayer()
    ; NOTE: the NPC branch below already checks !a.IsDead() — this one didn't, which is the actual gap
    ; that let a genuinely-dead player through when Acheron's defeat flag raced an actual death.
    If p && !p.IsDead() && Acheron.IsDefeated(p) && StorageUtil.GetIntValue(p, "SNAcheron.Held", 0) == 0
        Return p
    EndIf
    Actor[] d = Acheron.GetDefeated(true)
    Actor best     = None
    Float bestDist = 999999.0
    Int i = 0
    While i < d.Length
        Actor a = d[i]
        If a && a != p && !a.IsDead() && StorageUtil.GetIntValue(a, "SNAcheron.Held", 0) == 0
            Float dist = 0.0
            If p
                dist = p.GetDistance(a)
            EndIf
            If dist < bestDist
                bestDist = dist
                best = a
            EndIf
        EndIf
        i += 1
    EndWhile
    Return best
EndFunction
