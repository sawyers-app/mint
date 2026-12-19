# Menu icons

Menu icons for the apps whose menu entry this installer writes itself. They are
images from AmRRON's setup scripts, used with AmRRON's permission:

- Repository: https://gitlab.com/amrron/setup-scripts (folder `images/`)
- Commit: `31c421c`
- Licence: GPL-3.0, the same as this project (see `LICENSE`)

The installer copies the file named in an app's `icon` field (apps.sh) into
`~/.local/share/icons/hicolor/<size>x<size>/apps/amrron-<id>.png`, and removes it
when the app is removed.

## Files from AmRRON, unchanged

Each is byte-for-byte the file at
`https://gitlab.com/amrron/setup-scripts/-/raw/31c421c/images/<file>`.

| File | SHA-256 | Used for |
|---|---|---|
| `commstat.jpg` | `d92b3f36e3b1c5c615542c4ce2c7b388dabc0a98aab91dd0a7a1b9d5a9d1681c` | source of `commstat-256.png` |
| `mercury.jpeg` | `fe61339e3ecd3557e1d0b89bdceeb57c193e755d80860851989365868abe3061` | source of `mercury-64.png` |
| `ragtime.png` | `4559e108435a52eaca4cf410d6a152290e7f5f03361322db922ead807e744e49` | Ragtime |
| `qttermtcp.png` | `4a210458cbf246109012896e1abc4bf3dda09ffda22bda6acf750c41740dfcf0` | QtTermTCP |
| `yaaclogo.png` | `1a19d37c4f40112535264e4f858b44729dbd44d102b87bc9f0f6b7d2ee731101` | source of `yaaclogo-256.png` |
| `tnc_icon.png` | `20415af51a453bda898ed4d5e750a62319ccf2f97796dc499c8e87b2063e7a81` | source of `tnc_icon-128.png` |

## Converted copies

An icon theme needs a square PNG of a standard size, so four were converted
(macOS `sips`; the picture itself is unchanged, only scaled and padded):

| File | SHA-256 | Made from | How | Used for |
|---|---|---|---|---|
| `commstat-256.png` | `c4f27c0b27ffe986d2ba4d12b0d878a0b8f6488dfc01cd3e3f61b603a5096c06` | `commstat.jpg` (800x575) | PNG, scaled to 256 wide, padded to 256x256 | CommStat, CommStat One |
| `mercury-64.png` | `8c4a4145aba4d7e347b1cc5a8568c389e572a9245364804f64e864b6cc815881` | `mercury.jpeg` (60x60) | PNG, padded to 64x64 | Mercury Modem |
| `yaaclogo-256.png` | `e7c16d8638600b6e8ea4241229aab2bedada6031fe998cd20f752211ce1608c2` | `yaaclogo.png` (256x128) | padded to 256x256 | YAAC |
| `tnc_icon-128.png` | `021dacd7be2f2da3aa146402b283483d2e7dae031cf79cd5edf926dd2192bf13` | `tnc_icon.png` (175x175) | scaled to 128x128 | ARDOP screen (ardopcf) |

Adding an icon: put the file here, add its row above (with `sha256sum`), and name it
in the app's `icon` field. `tests/unit/icons.bats` checks every row and every field.
