# Health check

```vim
:checkhealth mdview
```

reports these sections: the environment, the installed assets, the
configuration, the running session, the optional companions, the display
language, the declared tools (with a lib.nvim that has `lib.nvim.deps`), and
the `:MDView` routes.

The asset section is the one to read after a failed first start — it says
whether the relay binary and the client bundle actually arrived.

See [installation.md](installation.md) for what the asset section is
verifying, and [companion-plugins.md](companion-plugins.md) for what the
optional-companions section is about.
