# Architecture

Metronome is a single-window macOS app for keeping time, built with SwiftUI and AVFoundation. It is a UI-free core library (`MetronomeCore`) under a thin app target (`Metronome`), with no server, network access or third-party packages. Features, shortcuts, build commands and releases are covered in the [README](README.md).

## Topology

```mermaid
flowchart LR
    subgraph app["Metronome (app)"]
        views["Main window and Settings"]
        snapshot["Snapshot tool"]
    end
    subgraph core["MetronomeCore (library)"]
        store["MetronomeStore"]
        engine["ClickEngine"]
        synth["SoundSynth"]
        tap["TapTempo"]
    end
    views -->|"edits, start and stop"| store
    store -->|"observed state"| views
    snapshot -->|"renders"| views
    snapshot -->|"drives its own instance"| store
    store -->|"tap times"| tap
    store -->|"settings as JSON"| defaults[("UserDefaults")]
    store -->|"config, start and stop"| engine
    engine -->|"beat and stop callbacks"| store
    engine -->|"asks for sample buffers"| synth
    engine -->|"samples"| output["AVAudioEngine output"]
    views -->|"launch at login"| login["macOS login items"]
```

| Part | Job | Where |
|---|---|---|
| Main window and Settings | Show the store and send edits to it. The four layouts are alternative views of the same store | [`Sources/Metronome`](Sources/Metronome) |
| Snapshot tool | Developer-only capture of the README screenshots, run when `METRONOME_SNAPSHOT` is set | [`Snapshot.swift`](Sources/Metronome/Snapshot.swift) |
| `MetronomeStore` | Owns settings and playback state, and persists settings | [`MetronomeStore.swift`](Sources/MetronomeCore/MetronomeStore.swift) |
| `ClickEngine` | Schedules ticks on the audio clock and reports beats back | [`ClickEngine.swift`](Sources/MetronomeCore/ClickEngine.swift) |
| `SoundSynth` | Generates the accent, beat and subdivision buffers for each sound | [`SoundSynth.swift`](Sources/MetronomeCore/SoundSynth.swift) |
| `TapTempo` | Turns recent tap times into a tempo | [`TapTempo.swift`](Sources/MetronomeCore/TapTempo.swift) |

## Main flow: playing a beat

```mermaid
sequenceDiagram
    participant View
    participant Store as MetronomeStore
    participant Engine as ClickEngine (main thread)
    participant Render as Render callback (audio thread)
    View->>Store: toggle()
    Store->>Engine: start()
    loop every audio buffer
        Render->>Render: count frames and mix the tick's sound
        Render-->>Engine: beat index and frame offset, only when a beat starts
        Engine->>Engine: wait for output latency plus frame offset
        Engine-->>Store: onBeat(beat)
        Store-->>View: currentBeat changes
    end
```

Edits made during playback go through `MetronomeStore.update`, which normalises them, saves them and hands the engine a new config. The render callback picks it up at its next buffer, without restarting.

When the output device or its format changes, the engine rebuilds its source node at the new sample rate and restarts if it was playing. If the restart fails, `onStopped` resets the store to stopped.

## Boundaries and constraints

### Timing and audio

- **Timing comes from the render callback's frame count, never from a timer.** A timer would let the click wander from the audio clock. Fractional frames carry over between ticks so that tempo does not drift.
- **Keep the render callback cheap.** It runs on the audio thread, so buffers are synthesised beforehand and outside the shared lock, and beats reach the main thread through a dispatch source that does not allocate. Blocking or allocating there risks audible dropouts.
- **State shared with the render callback lives behind the lock in `ClickEngine.Shared`.** The sequencer, current voice and playhead belong to the audio thread alone.
- **The UI beat is deliberately delayed** by the output latency. The render callback runs ahead of the speakers, so removing the delay makes the highlight lead the sound.
- **BPM counts beats of the time signature.** The note value (the lower number) is displayed but does not change the tick rate.

### Settings and presets

- **All edits go through `MetronomeStore.update`.** It is where values are clamped, saved and pushed to the engine.
- **Saved data must keep decoding.** All settings and presets are one JSON value in `UserDefaults`, and a key that fails to decode silently falls back to its default, which the next edit then saves.
  - A new setting must also be read in `MetronomeSettings.init(from:)`, or it resets on every launch.
  - A new `Preset` field must be decoded with a fallback, as `subdivision` is. Otherwise existing preset lists fail to decode and are replaced by the defaults.
  - Renaming or removing an enum case such as a `Sound` has the same effect on whatever stored it.
- **`accents` always holds the longest bar (16 beats).** Only the first `beats` are played, so shrinking and regrowing a bar restores its accents.

### App behaviour

- **Closing the main window stops playback**, so clicks never run with no visible way to stop them.
- **The snapshot tool must not touch real settings.** It uses its own `UserDefaults` suite and mutes playback.

## Key decisions

| Chosen | Instead of | Why |
|---|---|---|
| `AVAudioSourceNode` driven by frame counts | Timer-driven playback | The click stays locked to the audio clock |
| Sounds synthesised in code | Bundled audio files | The app ships without audio assets |
| Snapshot tool draws windows in-process | Screen capture | Needs no Screen Recording permission |
| CI on pull requests only ([#8](https://github.com/wezzcoetzee/metronome/pull/8)) | Also running on merge to `main` | The merge run repeated checks the pull request had already passed |
