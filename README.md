# riverose

Riverose kernel for Android. Currently supports Xiaomi SDM845 (`mi845`) devices.

## Variants

- **riverose**: Vanilla
- **riverosu**: [BakaSU](https://github.com/Baka-SU/BakaSU) + SUSFS

## Supported Devices

| Codename | Model |
| --- | --- |
| `dipper` | Xiaomi Mi 8 |
| `beryllium` | Xiaomi Pocophone F1 |
| `equuleus` | Xiaomi Mi 8 Pro |
| `perseus` | Xiaomi Mi MIX 3 |
| `polaris` | Xiaomi Mi MIX 2S |
| `ursa` | Xiaomi Mi 8 Explorer Edition |

## Sources

- Kernel (`mi845`): [`kisodev/android_kernel_xiaomi_sdm845`](https://github.com/kisodev/android_kernel_xiaomi_sdm845) (`17.0`)
- AnyKernel3: [`kisodev/AnyKernel3`](https://github.com/kisodev/AnyKernel3) (`Mi845`)
- Toolchain: AOSP Clang `r563880c` (`21.0.0`)

## Local Build

```bash
./scripts/build.sh \
  --variant riverosu \
  --device dipper \
  --kernel-dir /path/to/android_kernel_xiaomi_sdm845 \
  --bakasu-dir /path/to/BakaSU \
  --anykernel-dir /path/to/AnyKernel3 \
  --toolchain-dir /path/to/clang-r563880c
```

Clone `Baka-SU/BakaSU` without `--depth 1` and keep `--kernel-dir` path short.
