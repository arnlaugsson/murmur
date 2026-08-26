# Credits

## Scene recordings

murmur ships three cafes. All are field recordings from
[radio aporee ::: maps](https://archive.org/details/radio-aporee-maps) on the
Internet Archive, all under **Public Domain Mark 1.0** — no attribution is
required and there is no restriction on use. We credit the recordists anyway.

Recordists are named by their aporee handle; where that handle is an email
address, only the local part is reproduced here.

| Scene | Source | Recordist | Licence |
|---|---|---|---|
| **Isle of Wight** — Newport, art centre cafe | [aporee_20313_23631](https://archive.org/details/aporee_20313_23631) | bebrowed | Public Domain Mark 1.0 |
| **São Paulo** — Mooca, a chain cafe | [aporee_44077_50144](https://archive.org/details/aporee_44077_50144) | pedroolivato | Public Domain Mark 1.0 |
| **Indianapolis** — Wayne, restaurant (binaural) | [aporee_34660_39854](https://archive.org/details/aporee_34660_39854) | lawrencemedia | Public Domain Mark 1.0 |

**No recording ships without a row in this table.**

## Prepared loops

Each source was screened with `tools/screen-candidate.sh`, which picks the
steadiest stretch, then cut to a loop by `tools/prep-scene.sh`. Every loop is
4:56 long, 48 kHz stereo, AAC-LC 128 kbps, normalised to −23 LUFS, with a 4-second
seam crossfade.

| Loop | Prep | SHA-256 |
|---|---|---|
| `isle-of-wight.m4a` | `--start 35 --duration 300` | `de6541de396a4b7c8474fec5a7b63b8f7edb46909a545dcf0e85345df549bb37` |
| `sao-paulo.m4a` | `--start 140 --duration 300` | `0fd83001020d6c41d1236569c6528ea260f8db26d787e95db1a0744fe30ea4db` |
| `indianapolis.m4a` | `--start 5 --duration 300` | `166a9aae5fa726c0af938275e8b7b4e1bb06512c923a12c45685b1ead118ca63` |

These digests are the ones in `Scene.digest`, and the app verifies every cached
file against them on every play. Re-running `prep-scene.sh` produces a different
digest — the encoder is not bit-reproducible — so if you re-prep a scene, update
both here and in `Scene.swift`, and re-upload the loop.
