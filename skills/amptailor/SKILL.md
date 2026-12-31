---
name: amptailor
description: Open the AmpTailor full-screen studio workspace or tailor an amplifier, modeler preset, and DI recording to the user's specific electric guitar.
---

# AmpTailor Skill

To open or refresh the AmpTailor Studio UI in the Antigravity App, call the `amptailor_studio_open_amptailor` MCP tool (or open **AmpTailor** directly from **Plugins** in the left sidebar).

All AmpTailor sessions are real first-class Antigravity conversations tagged `amptailor` via `ConversationService`, so you can start, continue, rename, or archive them either from inside the full-screen AmpTailor Studio or from Antigravity's main conversation history.

## Guitar Locker & Always-Latest-Run Workflow

- Each electric guitar is stored as a first-class private profile under gitignored `memory/guitars/<guitarId>/`, with every `1 MΩ` Bench Check run saved inside `memory/guitars/<guitarId>/runs/<runId>/` and synced to `memory/guitars/<guitarId>/latest_scorecard.json` + `memory/guitars/active_context.md`.
- **Always use the most recent active Bench Check run** (`latest_scorecard.json` / `active_context.md`) of the active guitar when dialing in tones, Input EQ, gain staging, or modeler presets.
- **Meaningful Drift vs. Repeatability Variance**: Most repeat runs verify run-to-run measurement repeatability (`CV%`), while occasional runs reflect a real guitar modification, restring, or setup—or a measurement slip. When `hasMeaningfulDrift: true` is flagged on the latest run, talk through the flagged delta with the player before altering presets: offer a targeted step re-test (or run discard) if it was a test slip, or log the confirmed guitar change and advise whether presets need re-tailoring.
