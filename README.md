# my-dotfiles

Personal dotfiles repository with interactive, modular per-app installers.

## Structure

```text
my-dotfiles/
├── install.sh                 # Interactive root installer
├── LICENSE                    # MIT License
└── config/
    └── fastfetch/
        ├── config.jsonc       # Fastfetch config with silent 24h auto-update
        ├── img/               # Optional logo images
        └── install.sh         # Interactive fastfetch installer with live preview
```

## Quick Install

Run the interactive root installer (lets you select modules and logo options):

```bash
curl -fsSL https://raw.githubusercontent.com/Neutron84/my-dotfiles/main/install.sh | bash
```

Install only fastfetch (compact inline TUI with side-by-side live logo preview and 1s live image cycling; does not download images unless selected):

```bash
curl -fsSL https://raw.githubusercontent.com/Neutron84/my-dotfiles/main/config/fastfetch/install.sh | bash
```

Non-interactive fastfetch install (defaults to compact OS logo):

```bash
curl -fsSL https://raw.githubusercontent.com/Neutron84/my-dotfiles/main/config/fastfetch/install.sh | bash -s -- --yes
```

Or specify a logo directly (`auto`, `small`, `none`, `builtin:<name>`, `images`, `image:<file>`, `path:<file_or_dir>`):

```bash
curl -fsSL https://raw.githubusercontent.com/Neutron84/my-dotfiles/main/config/fastfetch/install.sh | bash -s -- --logo builtin:arch_small
curl -fsSL https://raw.githubusercontent.com/Neutron84/my-dotfiles/main/config/fastfetch/install.sh | bash -s -- --logo path:~/Pictures/logos
```

Local clone usage:

```bash
git clone https://github.com/Neutron84/my-dotfiles.git
cd my-dotfiles
./install.sh
./install.sh --list
./install.sh fastfetch
```

## Fastfetch Auto-Update

The fastfetch config includes a silent check at the top of `modules` that runs in the background at most once every 24 hours when online:

- Fetches `config.jsonc` from the direct GitHub raw URL and validates it before replacing the local file.
- Preserves your chosen logo preference (`cache/.logo_override`) across updates and skips downloading `img/` unless your config uses images.
- Clears compiled `cache/ff_cache*` and `cache/ff_vm*` binaries on update so they rebuild from the updated config.
- Updates apply starting on the next fastfetch run.

To disable auto-update locally, create an empty `.no_autoupdate` file in your fastfetch config directory:

```bash
touch ~/.config/fastfetch/.no_autoupdate
```

## License

MIT. See [LICENSE](LICENSE).
