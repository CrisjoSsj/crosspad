# Contributing to Crosspad

Thanks for helping! Issues and pull requests are welcome in English or Spanish.

## Reporting a problem

Open an issue with:

- your Mac model and macOS version;
- your tablet model, Android version and vendor skin (One UI, HyperOS, …);
- USB or Wi-Fi mode, and whether USB debugging is on;
- what you did, what you expected and what happened.

Crosspad's Mac logs help a lot:

```bash
log show --last 10m --predicate 'subsystem == "app.crosspad.mac"' --info --style compact
```

They never contain what you typed or copied.

## Adding your device to "Tested on"

If Crosspad works (or not) on your tablet, send a pull request that adds a row to the table in the README.

## Pull requests

1. Read [AGENTS.md](AGENTS.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
2. Write or update the tests first: `cd mac && swift test`, `cd android && ./test.sh`.
3. Keep the safety rules: the Mac always gets its cursor back, and nothing stays pressed on the tablet.
4. Use conventional commit messages (`feat:`, `fix:`, `docs:`…).
