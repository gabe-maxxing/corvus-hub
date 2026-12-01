# Folders, bundles and themes

Open **Folders → Demo: Desk**. Desk groups AeroSpace, Karabiner and Whitney in one page with shared Start and Stop controls and separate module settings. For AeroSpace and Karabiner, expand the settings sections to reach their native editors. Hub can attach to already-running AeroSpace and Whitney. An externally running service stays under its existing owner. Karabiner exposes a status check and settings through Desk.

Use **New folder**, **New bundle** or **New subfolder**. Drop items into a folder or choose **Add or tag**. A member can appear in several folders. Drag a member onto **Remove from folder** in the sidebar to remove that one membership. Cycles are rejected. **Open in graph** selects the folder or bundle node and shows its containment edges.

**Show in menu bar** creates a folder-specific item. Use **Copy Raycast URL** for a Quicklink, or export the shell command to a directory configured in Raycast Script Commands. Both open the existing Hub window.

## Share a bundle

**Export Git bundle** creates a local Git repository with `bundle.toml`, a README and one Git submodule per module. A configured GitHub fork URL takes precedence. The Desk built-ins use their upstreams when no fork is configured. **Publish using App Forge** explicitly creates a public repository after checking that each submodule is public.

The export is a portable Git composition. The executable remains Corvus Hub.

## Customize

The global item picker and folder rows open the appearance editor. Supported icon prefixes are `emoji:`, `sf:`, `court:crow`, `court:harrie` and `sprite:`. Upload PNG or GIF files, or save a 32×32 sprite with up to 16 frames from **Sprites**. The built-in library contains the existing Corvus Hub crow and Harrie masks. Sidebar labels support pinning, visibility, size and color gradients. Folder pages support font, background and accent overrides.

Hub stores membership in `[folders.*]` and appearance under `[theme.items.*]` in `~/.corvus/hub.toml`. The item table includes the readable reference beside its encoded key. **Export theme** saves the theme tables. Transfer custom sprite files or use a snapshot to move assets with them. Hub derives folder nodes and membership links in `brain.db` from the configuration.

**Save Git snapshot** commits the current folder and theme state and up to 5 MB of sprite assets below `~/.corvus/snapshots/`. **Refresh history** lists recent commits. **Restore** restores those collections and included assets. The snapshot history is local. Conversations, module configuration and unrelated Hub settings remain in their normal stores.
