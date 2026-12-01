# my-dotfiles

Personal dotfiles repository with modular per-app installers.

## Structure

```text
my-dotfiles/
├── install.sh                 # Root installer (installs all or selected modules)
├── LICENSE                    # MIT License
└── config/
    └── fastfetch/
        ├── config.jsonc       # Fastfetch config with silent 24h auto-update
        ├── img/               # Logo assets
        └── install.sh         # Standalone fastfetch installer
```

## Quick Install

Install all modules:

```bash
curl -fsSL https://raw.githubusercontent.com/Neutron84/my-dotfiles/main/install.sh | bash
```

Install only fastfetch:

```bash
curl -fsSL https://raw.githubusercontent.com/Neutron84/my-dotfiles/main/config/fastfetch/install.sh | bash
```

Or clone and run locally:

```bash
git clone https://github.com/Neutron84/my-dotfiles.git
cd my-dotfiles
./install.sh
```

Select specific modules or list available ones:

```bash
./install.sh --list
./install.sh fastfetch
```

## Fastfetch Auto-Update

The fastfetch config includes a silent check at the top of `modules` that runs in the background at most once every 24 hours when online:

- Fetches `config.jsonc` from the direct GitHub raw URL and validates it before replacing the local file.
- Syncs new or updated logo files in `img/` when `config.jsonc` changes.
- Clears compiled `cache/ff_cache*` and `cache/ff_vm*` binaries on update so they rebuild from the updated config.
- Updates apply starting on the next fastfetch run.

To disable auto-update locally, create an empty `.no_autoupdate` file in your fastfetch config directory:

```bash
touch ~/.config/fastfetch/.no_autoupdate
```

## License

MIT. See [LICENSE](LICENSE).
