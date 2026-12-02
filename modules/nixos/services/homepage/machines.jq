# inputs (slurped): $systems, $details, $pools, $smart, $stats as pocketbase
# list responses ($stats sorted -created so reversing lets the newest record
# per system win)
($systems[0].items | map({ (.id): .name }) | add // { }) as $names
| ($details[0].items | map({ (.system): . }) | add // { }) as $details
| ($stats[0].items | reverse | map({ (.system): .stats }) | add // { }) as $stats
| {
    machines: [
      $systems[0].items[]
      | ($details[.id] // { }) as $d
      | ($stats[.id] // { }) as $x
      | {
          name,
          status,
          cpu: .info.cpu,
          mem: .info.mp,
          disk: .info.dp,
          load: (.info.la // [ ]),
          uptime: .info.u,
          os: $d.os_name,
          kernel: $d.kernel,
          cpuModel: $d.cpu,
          cores: $d.cores,
          memTotal: $d.memory,
          # system_stats sizes are GiB; convert to bytes like the pool sizes
          rootFs: (
            if ($x.d // 0) > 0 then
              { size: ($x.d * 1073741824), used: (($x.du // 0) * 1073741824) }
            else
              null
            end
          ),
          extraFs: [
            ($x.efs // { }) | to_entries[]
            | select((.value.d // 0) > 0)
            | { name: .key, size: (.value.d * 1073741824), used: ((.value.du // 0) * 1073741824) }
          ],
          # memory sizes are GiB, gpu memory MiB
          memUsed: (($x.mu // 0) * 1073741824),
          memBuffCache: (($x.mb // 0) * 1073741824),
          memZfsArc: (($x.mz // 0) * 1073741824),
          swap: (($x.s // 0) * 1073741824),
          swapUsed: (($x.su // 0) * 1073741824),
          net: [ ($x.ni // { }) | keys[] ],
          temps: ($x.t // { }),
          gpus: [ ($x.g // { })[] | { name: .n, memUsed: (.mu // 0), memTotal: (.mt // 0), usage: (.u // 0), power: (.p // 0) } ]
        }
    ],
    pools: [
      $pools[0].items[]
      | {
          system: $names[.system],
          # btrfs filesystems are named b:<uuid> and carry the label in display_name
          name: (if (.display_name // "") != "" then .display_name else .name end),
          kind: (if (.name | startswith("b:")) then "btrfs" else "zfs" end),
          health,
          size,
          alloc,
          scrub,
          vdevs: [ .vdevs[]?.name ],
          datasets: [ .datasets[]? | { name, used, avail } ]
        }
    ],
    drives: [
      $smart[0].items[]
      | { system: $names[.system], name, model, serial, state, capacity, temp, hours }
    ]
  }
