# pi-lv2-scripts

Helper scripts for building neural amp modelling LV2 plugins on a Raspberry Pi 5
(trixie, aarch64) and deploying them to pi-Stomp, Zynthian and pipedal.

This is a standalone branch - it shares no history with the repo's other branches
and contains only these scripts.

## build-neural-lv2-pi.sh

| name | upstream | GUI |
|---|---|---|
| `nam` | mikeoliphant/neural-amp-modeler-lv2 | MOD GUI only (nothing over VNC) |
| `neuralrack` | brummer10/NeuralRack | native X11 |
| `ratatouille` | brummer10/Ratatouille.lv2 | native X11 |

```bash
./build-neural-lv2-pi.sh ratatouille --deploy pistomp,zynthian,pipedal
./build-neural-lv2-pi.sh all --deps
./build-neural-lv2-pi.sh nam --dry-run
```

Restores stripped `~/git` folders itself, uses `-j4` for the NAM cmake build, and
leaves the brummer10 makefiles single-job (they force `-j1` regardless). Refuses to
run if you are logged into the pistomp, zynthian or pipedal host.

Deploy targets:

- pi-Stomp: `pistomp@pistomp.local:/home/pistomp/.lv2/`
- Zynthian: `root@zynthian.local:/zynthian/zynthian-plugins/lv2/`
- pipedal: `root@pipedal.local:/usr/lib/lv2/`

## restore-repo.sh

Re-attaches a git checkout to an existing `~/git` folder without touching the files
already in it.

```bash
./restore-repo.sh Ratatouille.lv2 https://github.com/brummer10/Ratatouille.lv2
```
