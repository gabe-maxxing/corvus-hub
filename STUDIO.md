# Corvus Studio

The sidebar groups Command, Create, Workspace, System, and Preferences. Pin a page to keep it at the top. Custom folders and drag-and-drop memberships remain available.

- **Studio** sets the Hub name, accent, studio background, preview font and running Dock icon. Pick a Court icon, an SF Symbol or a sprite. An image import stays in the Hub's sprite library. Use **Option–Command–S** to open Studio.
- **Terminal** exports an Apple Terminal profile with the chosen accent, background, font and cursor color. Import it from Terminal Settings → Profiles. Copy or save a text banner, or export the first sprite frame as UTF-8 truecolor ANSI art. View that art with `cat <file.ans>` in a truecolor terminal.
- **Sprites** starts from a blank canvas, crow or star. Paint and erase on the 32×32 grid. Duplicate frames for animation and undo the last edit.
- **Machines** stores shortcuts to existing VMware Fusion `.vmx` files and the native Corvus OS app. A web-edition link is also available. Mark one as Corvus OS for the **Enter Corvus OS** button. Opening a machine starts or focuses it in Fusion. Other guests can keep running. Use **Option–Command–M** to open Machines.
- **OS Forge** drafts a name, palette and Court list through your configured orchestrator. Review and edit the fields before exporting. A selected Git checkout contributes its committed tree. The export places the branding in `corvus-variant/branding.toml`, with any matching saved Court sprites. Compatible Corvus Noctis checkouts also get a branded console title, accent and background, a branded serial banner, and a `court` shell command. Other source trees receive the manifest as an integration point. Building, booting and provisioning an OS remain separate steps.

Studio settings live in `[studio]` in `~/.corvus/hub.toml`. The app bundle and Finder icon retain their distribution appearance. The Dock override is loaded at launch.
