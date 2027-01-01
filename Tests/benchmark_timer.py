"""Measure local Play dispatch without contacting a device."""

import asyncio
import statistics
import time
from types import SimpleNamespace

import remote


async def benchmark():
    delays = []

    async def play():
        delays.append((time.time() - deadline) * 1000)

    tv = SimpleNamespace(remote_control=SimpleNamespace(play=play))
    for _ in range(100):
        deadline = time.time() + 0.045
        await remote.timed_play(tv, deadline)
    print("100 local mock Play calls (milliseconds)")
    print(
        f"Median {statistics.median(delays):.4f}  Mean {statistics.mean(delays):.4f}  "
        f"95th percentile {sorted(delays)[94]:.4f}  Max {max(delays):.4f}"
    )


if __name__ == "__main__":
    asyncio.run(benchmark())
