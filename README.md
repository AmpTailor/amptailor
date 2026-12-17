# AmpTailor

**Custom-fitted sound for your electric guitar, amplifier, pedals, and studio modeler — built on Google Antigravity.**

AmpTailor is a free and open-source Google Antigravity plugin and studio workbench. Rather than treating guitar presets as one-size-fits-all downloads, AmpTailor works alongside you in conversation—measuring your specific electric guitar and tailoring your amplifier, cabinet microphones, pedals, and modeler scenes to your instrument and hands.

- **Website:** [https://amptailor.com](https://amptailor.com)
- **Repository:** [https://github.com/AmpTailor/amptailor](https://github.com/AmpTailor/amptailor)
- **License:** Apache-2.0

---

## Architecture (Stage 1 — Native Antigravity Session Manager & 50/50 Split Studio)

AmpTailor runs **100% on the native Antigravity agent harness**—no custom LLM harness, no separate API keys, and no shadow conversation database:

1. **Full-Screen Studio Sidecar (`sidecars/studio/`):**
   - Uses Antigravity's native `sidecar_sdk` (`SIDECAR_UI_ENTRYPOINT_FULL_PANE` and `SIDECAR_UI_ENTRYPOINT_AUX_PANE`).
   - Connects directly to Antigravity's local `product.v1.ConversationService` (`CreateConversation`, `ListConversations`, `GetConversation`, `UpdateConversation`) to start, list, continue, rename, pin, tag, and archive `amptailor`-tagged conversations—staying completely unified with Antigravity's built-in conversation history.
2. **Native 50/50 Conversation & Workbench Split:**
   - Selecting or starting a conversation calls `window.sidecar.ui.toggleConversation(conversationId)` to mount Antigravity's real native chat pane (full streaming, `/` slash commands, `@` mentions, drag-and-drop audio/preset uploads, and tool approvals) directly beside the 50% **AmpTailor Workbench Stage**.
3. **Privacy by Construction (`memory/`):**
   - Personal guitar profiles, studio routing notes, raw DI takes, and personal presets live strictly inside `memory/` (gitignored), keeping public commits clean.

## Local Installation

Clone or symlink this repository into `~/.gemini/config/plugins/amptailor`, then enable **AmpTailor** under **Plugins → Installed** in the Antigravity App.
