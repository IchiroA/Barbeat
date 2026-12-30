#!/bin/bash
# Builds and runs the offscreen effect renderer (see main.swift).
set -euo pipefail
cd "$(dirname "$0")/../.."
S=Sources/MenuBarEQ
mkdir -p .build
if [ ! -x .build/render-effects ] || [ -n "$(find $S scripts/render-effects -newer .build/render-effects -name '*.swift' | head -1)" ]; then
  swiftc -O -o .build/render-effects $S/SpectrumAnalyzer.swift $S/SampleRingBuffer.swift $S/BeatTracker.swift \
    $S/KaleidoscopeRenderer.swift $S/Lights/LightShow.swift $S/Lights/MusicChanges.swift $S/Effects/{EffectMusic,EffectStage,EffectKind,Liquid,Looks,Remix,KaleidoscopeLook,Club,ClubBodies,ClubCast,ClubMoves,ClubTricks,ClubCrowd,ClubLights,ClubCameras,ClubShaders}.swift \
    scripts/render-effects/main.swift
fi
exec .build/render-effects "$@"
