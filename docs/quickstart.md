# Quickstart

Open a Markdown file and start a session — the first run downloads the relay
binary and the client bundle, and nothing else is needed:

```vim
:MDView start
```

Then, once the tab is open:

```vim
:MDView cursor caret  " mark the exact cursor column (default: the cursor line)
:MDView theme plain   " switch the preview theme
:MDView overlay toc   " mount a floating table of contents
:MDView pin           " hold the preview on this document
:MDView standalone    " hand it to the relay's own file watcher; survives :qa
:MDView stop
```

Verify your setup any time with:

```vim
:checkhealth mdview
```

See [commands.md](commands.md) for the full subcommand reference,
[configuration.md](configuration.md) for every `setup()` option, and
[health.md](health.md) for what the health check reports.
