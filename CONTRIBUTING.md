# Contributing

Thanks for your interest in Hausmeister!

## Reporting bugs and suggesting ideas

Open an [issue](https://github.com/Lmntrixpy/Hausmeister/issues). For bugs, please include:

- the app version (Settings → About → About Hausmeister), device and iOS version
- your Home Assistant version
- what you did, what you expected and what happened instead
- for display problems, the YAML of the affected card and a screenshot

> [!WARNING]
> Issues are public. Remove access tokens, server addresses, location data and other private details from YAML, logs and
> screenshots first.

[TODO.md](TODO.md) lists existing ideas, and what is deliberately left out.

## Setting up the project

Follow [Getting started](README.md#getting-started), and [Running on a real device](README.md#running-on-a-real-device)
if you need signing. Then enable the pre-commit hook, which keeps team and bundle IDs out of the project file:

```sh
git config core.hooksPath .githooks
```

`scripts/update-simulators.sh` builds the app once and installs it on every booted simulator, including the watch app on
Apple Watch simulators.

## Making changes

- For larger changes, open an issue first so we can agree on the approach.
- Put logic in `Packages/HausmeisterKit` where possible, so that `swift test` covers it without a simulator.
  [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) describes the reasons behind the current design; please update it when you
  change a decision.
- The app never simulates states. Home Assistant is the only source of truth.
- UI texts are in `Hausmeister/Localizable.xcstrings`. The keys are the German texts; add English and French translations
  for new ones.
- `PRIVACY.md` and `Hausmeister/Features/Settings/PrivacyPolicyView.swift` describe the same policy. Change both
  together.
- Never commit real server addresses, tokens, entity names or dashboard exports. Use example values in tests, such as
  `192.168.1.10`.

## Running the tests

```sh
cd Packages/HausmeisterKit
swift test
```

For changes to the push server, also run [its tests](PushServer/README.md#tests).

### Optional tests

These only run when the environment variable is set:

| Variable | Purpose |
|---|---|
| `HAUSMEISTER_FIXTURE=/path/to/export.json` | Checks the parser against the export of a real instance |
| `HATERMINAL_SSH_TEST=user@host:port:/path/to/key` | Tests the SSH shell against a real server, ideally a throwaway `sshd` on 127.0.0.1. Run it with `swift test --filter SSHIntegration` |

Exports of a real instance contain private data and don't belong in the repository.

## License of contributions

By submitting a contribution, you agree that it is licensed under the project's license,
the [PolyForm Noncommercial License 1.0.0](LICENSE). If you port code from another project, make sure its license allows
this and add it to [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
