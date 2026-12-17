# Aphelion runtime profiles (TB375FC OneUI port)

One kernel, runtime switching. No separate energy/performance builds, no
thermal-throttling disable, no trip-point raising. Vendor drivers (GPU,
cpufreq, thermal, display) are prebuilt `.ko` behind the frozen GKI KMI;
profiles only use public sysfs/sysctl surfaces those drivers already expose.

| Profile | Spectrum | RT uclamp | PELT | CPU max/min | GPU max/min | I/O | Refresh |
|---|---|---|---|---|---|---|---|
| Battery | 2 | 256 | x1 | 70% / 10% | 60% / 10% | kyber | 90Hz |
| Balanced (default) | 0 | 512 | x2 | 100% / 10% | 100% / 10% | bfq | 120Hz |
| Performance | 1 | 768 | x4 | 100% / 30% | 100% / 30% | mq-deadline | 120Hz |
| Gaming | 3 | 896 | x4 | 100% / 50% | 100% / 50% | none | 120Hz |

All profiles use schedutil (rate limits differ). The prime-pin guard keeps
`scaling_min_freq` strictly below max in every profile — the OneUI power HAL
pinning min=max=3.35GHz is the heat bug this fork exists to fix, and no
profile reintroduces it. Gaming is refused above 75C hottest valid zone;
dead zones (-40C PA, -274C virtual) are ignored, not faked.

## Use

```sh
su -c 'sh /data/adb/modules/aphelion_profiles/aphelion-profile.sh balanced'
su -c 'sh /data/adb/modules/aphelion_profiles/aphelion-profile.sh status'
```

Interface: KernelSU module in `tools/aphelion-profiles/ksu-module/`
(action button cycles profiles, `service.sh` reapplies on boot, saved to
`/data/adb/aphelion/profile`, mirrored to `persist.spectrum.profile` for
Spectrum-aware QS tiles/apps). A native QS tile needs a small companion app;
the Spectrum property is the contract it should read/write.

## KernelX audit note

`ImKKingshuk/KernelX` (GPL-3.0, shell kitchen) was audited 2026-12-18: no
network/exfiltration code found, but it is a generic patch/build/ramdisk
kitchen with `eval` patch execution and no runtime profile/governor logic,
and GPL-3.0 code cannot be copied into this GPL-2.0 tree. Nothing was taken
from it; this profile system is original.

## Measure before claiming

A/B per profile, same workload: frame jank p99, app launch, idle drain mA,
SOT, skin/SoC temps, prime freq residency. No benchmark, no claim.
