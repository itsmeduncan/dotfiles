-- "Open in Neovim" — a LaunchServices document handler for markdown files.
--
-- lib/macos.sh compiles this to ~/Applications/Open in Neovim.app with
-- `osacompile`, stamps it with a stable bundle id, and registers it as the
-- default .md app via `duti`. Opening a markdown file (Finder double-click,
-- `open foo.md`, a link handoff) opens nvim on it in a new Rex tab, in the
-- file's folder. Launching the app with no file opens nvim in a new Rex tab.
--
-- Why the shell wrapper: nvim is mise-managed and needs its tooling (ripgrep,
-- language servers, node for markdown-preview) on PATH. Routing through
-- `/bin/zsh -ilc 'exec nvim "$@"'` sources the full login+interactive
-- environment first, so nvim starts exactly as it does from the terminal,
-- whatever environment Rex's `run command` gives the line.
--
-- Edit this source, then re-run `./install.sh --only=macos` to rebuild the app.

on open theFiles
	repeat with f in theFiles
		set p to POSIX path of f
		set d to do shell script "dirname " & quoted form of p
		tell application "Rex"
			activate
			run command "/bin/zsh -ilc 'exec nvim \"$@\"' nvim " & quoted form of p at d
		end tell
	end repeat
end open

on run
	tell application "Rex"
		activate
		run command "/bin/zsh -ilc 'exec nvim'"
	end tell
end run
