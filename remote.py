import asyncio, sys, os, time, statistics, pathlib, ipaddress
import json, signal, math
import re, socket
from pyatv.const import PowerState, FeatureName, FeatureState
from pyatv.exceptions import ProtocolError
import pyatv
from pyatv.protocols.mrp import messages, protobuf
from pyatv.core.scan import UnicastMdnsScanner, mdns
from pyatv.const import Protocol, OperatingSystem
from pyatv.storage.file_storage import FileStorage

os.umask(0o077)
root = pathlib.Path.home() / "Library/Application Support/Petrova"
root.mkdir(exist_ok=True, parents=True)


def emit(event, **data):
    print(json.dumps(dict(event=event, **data)), flush=True)


def check(condition, message):
    if not condition:
        raise ValueError(message)


def identity(tv):
    service = tv.get_service(Protocol.AirPlay)
    value = (service and service.identifier) or tv.identifier
    return value.lower() if isinstance(value, str) else None


def local_ip(host):
    address = ipaddress.IPv4Address(host)
    check(
        address.is_private
        and not address.is_reserved
        and not address.is_loopback
        and not address.is_unspecified,
        "Enter a private Apple TV address.",
    )
    return str(address)


async def resolve(host):
    if re.fullmatch(r"[0-9.]+", host):
        return local_ip(host)
    check(
        len(host) <= 253
        and all(
            re.fullmatch(r"[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?", part)
            for part in host.rstrip(".").split(".")
        ),
        "Enter an IP address or hostname.",
    )
    try:
        records = await asyncio.wait_for(
            asyncio.get_running_loop().getaddrinfo(
                host, None, family=socket.AF_INET, type=socket.SOCK_STREAM
            ),
            3,
        )
        return next(local_ip(row[4][0]) for row in records)
    except (OSError, TimeoutError, StopIteration):
        raise ValueError(
            "Couldn’t find that name. Try the address in Apple TV Settings → Network."
        )


class SavedBrowser(UnicastMdnsScanner):
    # pyatv's normal direct lookup also attempts to wake sleeping devices.
    async def _get_services(self, host, timeout):
        try:
            return await mdns.unicast(
                self.loop, str(host), self.services, timeout=timeout
            )
        except (OSError, TimeoutError):
            return mdns.Response([], False, None)


async def direct_discovery(loop, hosts):
    results = await asyncio.gather(
        *(resolve(host) for host in hosts), return_exceptions=True
    )
    addresses = {ipaddress.IPv4Address(ip) for ip in results if isinstance(ip, str)}
    if not addresses:
        return []
    browser = SavedBrowser(list(addresses), loop)
    for proto, methods in pyatv.PROTOCOLS.items():
        browser.add_service_info(proto, methods.service_info)
        for service, handler in methods.scan().items():
            browser.add_service(service, handler, methods.device_info)
    return (await browser.discover(4)).values()


def verify_device(tv, expected):
    check(
        not expected or identity(tv) == expected,
        "The Apple TV at this address has changed. Choose your Apple TV again.",
    )


def connected_power(atv):
    # Only read the Companion session's existing snapshot. No command or retry.
    try:
        state = atv.power.get(Protocol.Companion).power_state
    except Exception:
        return "unknown"
    return {PowerState.On: "awake", PowerState.Off: "asleep"}.get(state, "unknown")


async def connect(
    host,
    proto=Protocol.Companion,
    expected=None,
    *,
    allow_pair=True,
    automatic=False,
    announce=True,
):
    loop = asyncio.get_running_loop()
    db = FileStorage(str(root / "devices.json"), loop)
    await db.load()
    if automatic:
        matches = await direct_discovery(loop, [host])
        for config in matches:
            if config.ready:
                config.apply(await db.get_settings(config))
    else:
        matches = await pyatv.scan(
            loop, hosts=[str(ipaddress.IPv4Address(host))], storage=db, timeout=4
        )
    tv = next(
        (
            t
            for t in matches
            if t.device_info.operating_system == OperatingSystem.TvOS
            and t.get_service(proto)
        ),
        None,
    )
    if not tv:
        raise ValueError(
            "Wake Apple TV and retry. If its address changed, select the TV name to reconnect."
        )
    verify_device(tv, expected)
    check(not automatic or not tv.deep_sleep, "Apple TV is sleeping.")
    if not tv.get_service(proto).credentials:
        check(allow_pair and not automatic, "Reconnect Apple TV to monitor playback.")
        emit("info", text="Enter the Apple TV PIN in the pairing dialog.")
        p = await pyatv.pair(tv, proto, loop, storage=db, name="Petrova")
        try:
            await p.begin()
            proc = await asyncio.create_subprocess_exec(
                "/usr/bin/osascript",
                "-e",
                'text returned of (display dialog "Enter the four-digit PIN shown on your Apple TV." with title "Petrova • Pair Apple TV" default answer "" with hidden answer giving up after 90)',
                stdout=-1,
            )
            val = (await proc.communicate())[0].strip()
            if len(val) != 4 or not val.isdigit():
                raise ValueError("Pairing canceled")
            p.pin(int(val))
            await p.finish()
            if not p.has_paired:
                raise ValueError("Pairing failed")
            await db.save()
        finally:
            await p.close()
    atv = await pyatv.connect(tv, loop, protocol=proto, storage=db)
    if announce:
        emit(
            "connected",
            name=tv.name,
            host=host,
            identifier=identity(tv),
            power=connected_power(atv) if proto == Protocol.Companion else None,
        )
    return atv


class EditorClock:
    """Start at the confirmed pause and use elapsed local time between player updates."""

    def __init__(self):
        self.title = None
        self.paused = None
        self.anchor = None
        self.started = 0
        self.base = 0

    def position(self, title, state, raw, stamp, rate, estimate, now):
        if self.title != title:
            self.__init__()
            self.title = title
        if state == "Paused":
            self.paused = raw
            self.anchor = None
            return raw
        if state != "Playing" or raw is None or not math.isfinite(raw) or rate != 1:
            self.anchor = None
            self.paused = None
            return estimate
        if self.anchor != (raw, stamp):
            if self.paused is not None and abs(raw - self.paused) < 0.5:
                self.base = raw
            elif self.anchor is None:
                self.base = estimate if estimate is not None else raw
            else:
                projected = self.base + now - self.started
                # Repeated metadata must not add startup time a second time.
                self.base = raw if abs(raw - projected) > 0.25 else min(raw, projected)
            self.paused = None
            self.anchor = (raw, stamp)
            self.started = now
        return self.base + (now - self.started)


class BreakDetected(ValueError):
    pass


def check_break(tv, player, expected="", duration=None):
    title = (player.title or "").strip().casefold()
    length = player.total_time
    if re.fullmatch(
        r"(?:ad|advertisement|commercial|ad break)(?:\s+\d+\s*(?:of|/)\s*\d+)?", title
    ) and (not length or length <= 300):
        raise BreakDetected("Ad detected. Use an ad-free stream for accurate timing.")
    if duration and duration > 600 and length and 0 < length <= 300:
        raise BreakDetected(
            "The movie changed to a short clip. It may be an ad. Check the TV."
        )
    if expected and title and title != expected.strip().casefold():
        return
    try:
        unavailable = (
            tv.features.get_feature(FeatureName.SetPosition).state
            == FeatureState.Unavailable
        )
    except (AttributeError, NotImplementedError):
        return
    if unavailable and player.device_state.name == "Playing" and title:
        raise BreakDetected(
            "Seeking is unavailable. Check for an ad or a playback restriction."
        )


async def read(tv, expected="", clock=None, duration=None):
    p = await tv.metadata.playing()
    check_break(tv, p, expected, duration)
    title = (p.title or "").strip()
    check(
        title,
        f"Open “{expected.strip()}” on Apple TV, then try again."
        if expected
        else "Open a movie on Apple TV.",
    )
    check(
        not expected or title.casefold() == expected.strip().casefold(),
        f"Another movie is open. Navigate to “{expected.strip()}” on Apple TV and try again.",
    )
    field = tv.metadata.get(Protocol.MRP).psm.playing.metadata_field
    raw = field("elapsedTime")
    pos = raw if p.device_state.name == "Paused" else p.position
    if p.device_state.name == "Playing" and raw is not None and math.isfinite(raw):
        stamp = field("elapsedTimeTimestamp")
        if stamp and math.isfinite(stamp) and field("playbackRate") == 1:
            age = time.time() - (stamp + 978307200)
            if 0 <= age < 86400 and (not p.total_time or raw + age < p.total_time):
                pos = raw + age
    if clock:
        pos = clock.position(
            title,
            p.device_state.name,
            raw,
            field("elapsedTimeTimestamp"),
            field("playbackRate"),
            pos,
            time.monotonic(),
        )
    return title, p.device_state.name, pos, p.total_time


async def hold_pause(tv):
    companion = tv.remote_control.get(Protocol.Companion)
    if companion is not None:
        try:
            await companion.pause()
            return
        except Exception:
            pass
    await tv.remote_control.pause()


async def wait_for_pause(tv, title, *, settling=False):
    # A command acknowledgement can precede the player's state update by seconds.
    await tv.remote_control.pause()
    for index in range(40):
        await asyncio.sleep(0.15)
        _, state, position, _ = await read(tv, title)
        rate = tv.metadata.get(Protocol.MRP).psm.playing.metadata_field("playbackRate")
        if state == "Paused" and rate in (None, 0):
            return position
        if index in (9, 19, 29) or (index == 3 and not settling):
            await hold_pause(tv)
    raise ValueError("Apple TV hasn’t confirmed the pause. Check the player.")


class PreviewTimeout(ValueError):
    pass


async def pause_preview(tv, title, target, sought, *, step=False):
    """Catch players that resume when the seek finishes buffering."""
    await tv.remote_control.pause()
    anchor = None
    stable = 0
    retries = 0
    for index in range(40):
        await asyncio.sleep(0.15)
        _, state, position, _ = await read(tv, title)
        # tvOS can report the old paused position while starting the new one.
        # Cover that gap without waiting for a Playing notification.
        if sought and index < 2:
            await hold_pause(tv)
        rate = tv.metadata.get(Protocol.MRP).psm.playing.metadata_field("playbackRate")
        if state != "Paused" or rate not in (None, 0):
            stable = 0
            anchor = None
            if (
                index >= 2
                and retries < 4
                and (state == "Playing" or rate not in (None, 0))
            ):
                await hold_pause(tv)
                retries += 1
            continue
        if (
            position is None
            or not math.isfinite(position)
            or abs(position - target) > 2
        ):
            stable = 0
            anchor = None
            continue
        if anchor is None or abs(position - anchor) >= 0.005:
            anchor = position
            stable = 0
        stable += 1
        if step and abs(position - target) <= 0.002 and stable >= 3 and index >= 6:
            return position
        # Watch for at least 3.6 s, including 1.5 s at the same paused position.
        if index >= 23 and stable >= 11:
            return position
    raise PreviewTimeout(
        "Couldn’t confirm a paused scene. Check Apple TV and try again."
    )


def whole(value):
    return value is not None and math.isfinite(value) and value == round(value)


def service(tv):
    try:
        app = tv.metadata.app
        return app.identifier if app and isinstance(app.identifier, str) else None
    except (AttributeError, NotImplementedError):
        return None


async def go_to_scene(tv, title, target, length, *, scheduling=False, coarse=False):
    if scheduling:
        emit("info", text="Going to 00:00…" if target == 0 else "Syncing playback…")
    else:
        emit("info", text="Pausing Apple TV…")
    position = await wait_for_pause(tv, title)
    for attempt in range(3):
        if not scheduling:
            emit(
                "info",
                text="Finding the scene…"
                if not attempt
                else "Fine-tuning the position…",
            )
        gap = (
            abs(position - target)
            if position is not None and math.isfinite(position)
            else math.inf
        )
        try:
            if gap > 0.002:
                # Short seeks can be ignored. Move clear before returning to the cue.
                if gap < 1:
                    distance = 2 if coarse or scheduling else 1.5
                    away = (
                        target - distance if target >= distance else target + distance
                    )
                    if not length or away < length:
                        await tv.remote_control.set_position(away)
                        await pause_preview(tv, title, away, True, step=True)
                await tv.remote_control.set_position(target)
            position = await pause_preview(tv, title, target, gap > 0.002)
            if (
                not whole(target)
                and whole(position)
                and 0.002 < abs(position - target) < 1
            ):
                # A fractional preview was rounded. Preserve the requested cue.
                return position
            if (
                (scheduling and target > 0)
                or abs(position - target) <= 0.002
                or attempt == 2
            ):
                return position
        except PreviewTimeout:
            if attempt == 2:
                raise
            position = await wait_for_pause(tv, title)


async def prepare(q, position_movie, buffer=5):
    try:
        tv = await connect(q["host"], Protocol.AirPlay, q.get("identifier"))
    except (ProtocolError, TimeoutError) as error:
        if q["mode"] not in ("preview", "arm") or not (
            isinstance(error, TimeoutError) or isinstance(error.__cause__, TimeoutError)
        ):
            raise
        emit("info", text="Reconnecting to Apple TV…")
        await asyncio.sleep(0.5)
        tv = await connect(
            q["host"], Protocol.AirPlay, q.get("identifier"), allow_pair=False
        )
    try:
        await asyncio.sleep(0.7)
        title, state, x, length = await read(
            tv, q.get("title", ""), duration=q.get("duration")
        )
        if q["mode"] == "read":
            emit("movie", name=title, position=x, duration=length, phase=state)
            return
        check(
            not length or q["cue"] < length,
            "The cue falls after the end of this title.",
        )
        check(
            not q.get("duration") or not length or abs(q["duration"] - length) <= 1,
            "The runtime differs. Edit the scene to save a scene for this edition.",
        )
        n = None
        if q["mode"] == "preview":
            n = q["cue"]
            check(math.isfinite(n) and n >= 0, "Enter a valid scene time.")
            if q.get("coarse") and service(tv) == q.get("service"):
                return await go_to_scene(
                    tv, title, math.floor(n), length or q.get("duration"), coarse=True
                )
            return await go_to_scene(tv, title, n, length or q.get("duration"))
        elif position_movie:
            current_service = service(tv)
            check(
                not q.get("_service") or q["_service"] == current_service,
                "Streaming app changed. Check the movie and schedule again.",
            )
            q["_service"] = current_service
            elapsed = time.time() - q["start"]
            if elapsed >= 0:
                # Seek in whole seconds, then schedule from the actual paused time.
                n = math.ceil(elapsed + buffer)
                check(
                    n < q["cue"] - 0.01,
                    "Too little time to sync. Choose a later scene time.",
                )
            elif state != "Paused" or x != 0:
                n = 0
        if n is not None:
            if q["mode"] == "arm" and n > 0:
                emit("syncing")
            actual = await settled_pause(tv, q, n) if n > 0 else None
            if actual is None or abs(actual - n) > 2:
                actual = await go_to_scene(
                    tv, title, n, length or q.get("duration"), scheduling=True
                )
            check(
                0 <= actual < q["cue"] and (n > 0 or actual < 1),
                "Apple TV couldn’t rewind this movie. Check the player.",
            )
            return actual
        check(
            state == "Paused" and x is not None and math.isfinite(x),
            "Pause the movie on Apple TV before continuing.",
        )
        await asyncio.sleep(0.55)
        _, state, y, _ = await read(tv, title)
        check(
            state == "Paused" and y is not None and abs(x - y) < 0.005,
            "Apple TV is still moving. Pause and retry.",
        )
        return y
    finally:
        tv.close()


async def monitor(host):
    """ICMP probes are independent of player controls and never adjust the schedule."""
    import re

    try:
        if not ipaddress.IPv4Address(host).is_private:
            return
    except ValueError:
        return

    samples = []
    while True:
        proc = None
        try:
            proc = await asyncio.create_subprocess_exec(
                "/sbin/ping",
                "-n",
                "-c",
                "1",
                "-W",
                "800",
                host,
                stdout=-1,
                stderr=-3,
                env=dict(os.environ, LC_ALL="C"),
            )
            data, _ = await asyncio.wait_for(proc.communicate(), 2)
            match = re.search(rb"time[=<]([0-9.]+) ms", data)
            if match:
                sample = float(match.group(1))
                samples = (samples + [sample])[-20:]
                emit("ping", position=sample, median=statistics.median(samples))
            else:
                emit("ping")
        except (OSError, asyncio.TimeoutError):
            emit("ping")
        finally:
            if proc and proc.returncode is None:
                proc.kill()
                await proc.wait()
        await asyncio.sleep(2)


class MissedWindow(ValueError):
    pass


async def wait_for_time(when):
    # Check the wall clock itself at dispatch. The Mac can adjust it while
    # the monotonic clock keeps running, even in the last few milliseconds.
    while (left := when - time.time()) > 0:
        if left > 0.025:
            await asyncio.sleep(min(5, left - 0.020))
        elif left > 0.001:
            await asyncio.sleep(0)
        else:
            # Bound each spin so a clock change never blocks cancellation.
            stop = time.monotonic() + 0.001
            while time.time() < when and time.monotonic() < stop:
                pass
            if time.time() < when:
                await asyncio.sleep(0)
    if left < -0.025:
        raise MissedWindow(
            "Missed the start window. Choose a later time and schedule again."
        )


async def measure_replies(tv):
    """Measure the first playback command and a follow-up three seconds later."""
    emit("progress", completed=0, total=2)
    readings = []
    for index in range(2):
        if index:
            await asyncio.sleep(max(0, first_sent + 3 - time.perf_counter()))
        sent = time.perf_counter()
        if index == 0:
            first_sent = sent
        try:
            await asyncio.wait_for(tv.remote_control.pause(), 3)
        except asyncio.TimeoutError as exc:
            raise ValueError("Apple TV didn’t reply. Run the test again.") from exc
        readings.append((time.perf_counter() - sent) * 1000)
        emit("progress", completed=index + 1, total=2)
    emit(
        "latency",
        roundTrip=readings[0],
        followUp=readings[1],
        recommended=readings[0] / 2,
    )


def calibrated_lead(samples):
    # Match PlaybackTiming.lead. Exclude isolated startup stalls.
    values = sorted(x for x in samples if math.isfinite(x) and 0 <= x <= 1000)
    check(len(values) >= 3, "Not enough valid starts to calibrate.")
    mid = values[len(values) // 2]
    limit = max(20, 3 * sorted(abs(x - mid) for x in values)[len(values) // 2])
    normal = [x for x in values if abs(x - mid) <= limit]
    check(len(normal) >= 3, "Playback timing varied too much to calibrate.")
    return (normal[0] + normal[-1]) / 2 if normal[-1] - normal[0] <= 40 else mid


async def calibrate(tv, request=None):
    await asyncio.sleep(0.9)
    full = bool(request and request.get("full"))
    expected = request["title"] if full else ""
    duration = request.get("duration") if full else None
    title, state, origin, length = await read(tv, expected, duration=duration)
    check(
        not duration or (length and abs(duration - length) <= 1),
        "Check the movie edition on Apple TV.",
    )
    check(
        state == "Paused"
        and origin is not None
        and math.isfinite(origin)
        and origin >= 0,
        "Pause a movie on Apple TV first.",
    )
    check(length and length - origin > 60, "Choose a spot with at least a minute left.")
    source = service(tv)
    resumes, resume_checks = [], []
    beginnings, beginning_checks = [], []
    fractional = False
    total = 20 if full else 10
    emit("progress", completed=0, total=total)
    try:
        for step in range(total):
            index = step // 2 if full else step
            beginning = full and step % 2 == 0
            check(not source or service(tv) == source, "Streaming app changed.")
            if beginning:
                await go_to_scene(tv, title, 0, length, scheduling=True)
            starts, checks = (
                (beginnings, beginning_checks)
                if beginning
                else (resumes, resume_checks)
            )
            lead = round(calibrated_lead(starts), 2) if index >= 6 else 0
            await asyncio.sleep(1.8 if index in (0, 3, 6, 9) else 0.6)
            _, phase, position, runtime = await read(tv, title, duration=length)
            check(
                runtime == length
                and (not source or service(tv) == source)
                and phase == "Paused"
                and position is not None
                and math.isfinite(position),
                "Playback changed. Calibration stopped.",
            )
            if full:
                check(
                    0 <= position <= 0.002 if beginning else position > 0.002,
                    "Apple TV couldn’t confirm the starting position.",
                )
            target = time.time() + 0.4 + lead / 1000
            sent = await timed_play(tv, target - lead / 1000)
            for _ in range(25):
                await asyncio.sleep(0.15)
                _, phase, _, runtime = await read(tv, title, duration=length)
                check(runtime == length, "Movie changed. Calibration stopped.")
                field = tv.metadata.get(Protocol.MRP).psm.playing.metadata_field
                raw, stamp = field("elapsedTime"), field("elapsedTimeTimestamp")
                if (
                    phase == "Playing"
                    and stamp
                    and raw is not None
                    and math.isfinite(raw)
                    and math.isfinite(stamp)
                    and stamp + 978307200 >= sent - 0.1
                    and (
                        field("playbackRate") == 1
                        or (
                            field("playbackRate") == 0
                            and startup_delay(
                                {"_playSent": sent, "_playPosition": position},
                                field,
                                time.time(),
                            )
                            is not None
                        )
                    )
                    and time.time() - sent >= 1.5
                ):
                    break
            else:
                raise ValueError("This player didn’t provide a fresh playback time.")
            if step > 0 and not fractional and whole(raw) and whole(position):
                raise ValueError(
                    "This player reports whole seconds. Millisecond calibration is unavailable."
                )
            fractional = fractional or not whole(raw) or not whole(position)
            began = stamp + 978307200 - (raw - position)
            delay = (began - sent) * 1000
            check(
                -100 <= delay <= 3500, "The player clock changed. Calibration stopped."
            )
            if index < 6:
                starts.append(delay)
            else:
                checks.append((target - began) * 1000)
            await wait_for_pause(tv, title)
            emit("progress", completed=step + 1, total=total)
    finally:
        if request is not None:
            request["_restoring"] = True
        _, _, _, current_length = await read(tv, title)
        if current_length == length and (not source or service(tv) == source):
            emit("info", text="Restoring the movie…")
            restored = await go_to_scene(tv, title, origin, length)
            check(
                abs(restored - origin) <= 0.002,
                "Check the paused position. Apple TV rounded the return seek.",
            )
        else:
            raise ValueError("Movie changed. Calibration stopped.")
    emit(
        "calibration",
        samples=resumes,
        checks=resume_checks,
        recommended=lead,
        beginningSamples=beginnings if full else None,
        beginningChecks=beginning_checks if full else None,
    )


def drift_sample(q, field, state, now, *, precise=False):
    """Compare the fractional MRP playhead with the target, excluding command lead."""
    elapsed = field("elapsedTime")
    stamp = field("elapsedTimeTimestamp")
    if (
        elapsed is None
        or not math.isfinite(elapsed)
        or elapsed < 0
        or not stamp
        or not math.isfinite(stamp)
    ):
        return None
    age = now - (stamp + 978307200)  # Seconds since Apple's 2001 epoch.
    if age < -0.1:
        return None
    if state == "Playing" and field("playbackRate") in (0, 1):
        # Some players publish a valid time anchor but leave rate at zero.
        # The monitor marks this 1x extrapolation as requiring manual confirmation.
        elapsed += age
    elif state != "Paused":
        return None
    ideal = q["cue"] - (q["goal"] - now)
    ms = (elapsed - ideal) * 1000
    return (ms if precise else round(ms)), age


class PlaybackLink:
    lost = False

    def connection_lost(self, exception):
        self.lost = True

    def connection_closed(self):
        self.lost = True


class PlaybackClock:
    """Refresh stalled Now Playing metadata without changing transport state."""

    def __init__(self):
        self.last = None
        self.retry = 0
        self.verified = None

    async def fields(self, tv, q):
        manager = tv.metadata.get(Protocol.MRP).psm
        playing = manager.playing
        field = playing.metadata_field
        stamp = field("elapsedTimeTimestamp")
        if field("playbackRate") != 0 or not stamp:
            self.last = None
            return field
        if asyncio.get_running_loop().time() < self.retry:
            return field
        try:
            request = messages.playback_queue_request(playing.location, 0, 0)
            options = protobuf.extract_inner(request)
            options.includeMetadata = True
            options.includeInfo = True
            options.returnContentItemAssetsInUserCompletion = False
            response = await asyncio.wait_for(
                manager.protocol.send_and_receive(request), 0.6
            )
            items = protobuf.extract_inner(response).playbackQueue.contentItems
            (item,) = items
            meta = item.metadata
            if (
                manager.playing is not playing
                or field("elapsedTimeTimestamp") != stamp
                or meta.title.strip().casefold() != q["title"].strip().casefold()
                or (q.get("duration") and abs(meta.duration - q["duration"]) > 1)
                or not all(
                    meta.HasField(k)
                    for k in ("elapsedTime", "elapsedTimeTimestamp", "playbackRate")
                )
                or meta.elapsedTimeTimestamp < stamp
                or meta.playbackRate not in (0, 1)
                or not math.isfinite(meta.elapsedTime)
                or not -0.1
                <= time.time() - (978307200 + meta.elapsedTimeTimestamp)
                <= 30
            ):
                self.last = None
                return field
            rate = meta.playbackRate
            anchor = (meta.elapsedTimeTimestamp, meta.elapsedTime)
            if rate == 0 and self.last:
                dt = anchor[0] - self.last[0]
                # Verify progression from distinct fractional readings, never from polling time.
                if (
                    0.4 <= dt <= 3
                    and not whole(anchor[1])
                    and abs(anchor[1] - self.last[1] - dt) < 0.01
                ):
                    self.verified = anchor
                if (
                    self.verified == anchor
                    and time.time() - (anchor[0] + 978307200) < 1.5
                ):
                    rate = 1
            if self.last is None or anchor[0] - self.last[0] >= 0.4:
                self.last = anchor
            return {
                "elapsedTime": anchor[1],
                "elapsedTimeTimestamp": anchor[0],
                "playbackRate": rate,
            }.get
        except Exception:
            # Queue metadata is optional. Back off when the app cannot provide it.
            self.retry = asyncio.get_running_loop().time() + 5
            self.last = None
            return field


def startup_delay(q, field, now):
    """Use only a new, advancing fractional anchor following our own Play."""
    sent, position = q.get("_playSent"), q.get("_playPosition")
    stamp, raw = field("elapsedTimeTimestamp"), field("elapsedTime")
    if sent is None or position is None or not stamp or raw is None or whole(raw):
        return None
    observed = stamp + 978307200
    advance = raw - position
    delay = observed - sent - advance
    if (
        0 < now - sent < 8
        and sent < observed <= now + 0.1
        and 0.05 <= advance <= now - sent + 0.1
        and 0 <= delay <= 1
    ):
        return delay
    return None


async def verify_start(tv, q, position):
    """Use the final control session's paused position, even after a reconnect."""
    when = q["start"] + position
    if not q.get("_service"):
        return position, when
    await asyncio.sleep(max(0, when - time.time() - 0.4))
    _, phase, current, length = await read(tv, q["title"], duration=q.get("duration"))
    check(service(tv) == q["_service"], "Streaming app changed.")
    check(
        not length or not q.get("duration") or abs(length - q["duration"]) <= 1,
        "Movie edition changed.",
    )
    if (
        phase != "Paused"
        or current is None
        or not math.isfinite(current)
        or abs(current - position) > 2
    ):
        raise MissedWindow("Apple TV moved. Schedule again.")
    if current != position:
        when = q["start"] + current
        if when <= time.time() or current < 0 or current >= q["cue"]:
            raise MissedWindow("Apple TV moved. Schedule again.")
        emit("plan", position=current, when=when)
    return current, when


async def timed_play(tv, when):
    await wait_for_time(when)
    sent = time.time()
    async with asyncio.timeout(4):
        await tv.remote_control.play()
    return sent


async def settled_pause(tv, q, target):
    """Let a seek land before stopping the player, then use its actual position."""
    title = q["title"]
    clock = tv.metadata.get(Protocol.MRP).psm
    stamp = clock.playing.metadata_field("elapsedTimeTimestamp")
    await tv.remote_control.set_position(target)
    for _ in range(45):
        await asyncio.sleep(0.06)
        _, phase, _, length = await read(tv, title, duration=q.get("duration"))
        check(
            not length or not q.get("duration") or abs(length - q["duration"]) <= 1,
            "Movie edition changed.",
        )
        check(
            not q.get("_service") or q["_service"] == service(tv),
            "Streaming app changed.",
        )
        field = clock.playing.metadata_field
        raw = field("elapsedTime")
        if (
            raw is not None
            and abs(raw - target) <= 2
            and (field("elapsedTimeTimestamp") != stamp or phase == "Paused")
        ):
            break
    # A rapid pause can retain the preceding Playing timestamp even when
    # the state has switched to Paused. Let playback advance past that anchor.
    moving_stamp = field("elapsedTimeTimestamp") if phase == "Playing" else None
    if moving_stamp:
        await asyncio.sleep(0.65)
    actual = await wait_for_pause(tv, title, settling=True)
    check(actual is not None and math.isfinite(actual), "Check the pause on Apple TV.")
    await asyncio.sleep(0.35)
    _, phase, confirmed, _ = await read(tv, title, duration=q.get("duration"))
    if phase != "Paused" or confirmed is None or abs(confirmed - actual) > 0.005:
        return await pause_preview(tv, title, target, True, step=True)
    if moving_stamp and not whole(raw) and confirmed == raw:
        # The status changed but the player still exposes its pre-pause time.
        return None
    return confirmed


async def timed_fix(tv, q):
    """Re-cue against the wall clock using the player's confirmed paused time."""
    title = q["title"]
    goal = q["goal"]
    zero = goal - q["cue"]
    lead = q.get("_liveLead", q.get("resumeLead", zero - q["start"]))
    check(math.isfinite(lead) and abs(lead) <= 3.001, "Check the playback lead.")

    async def inspect():
        _, phase, position, length = await read(tv, title, duration=q.get("duration"))
        check(
            not q.get("_service") or service(tv) == q["_service"],
            "Streaming app changed.",
        )
        check(
            not length or not q.get("duration") or abs(length - q["duration"]) <= 1,
            "Movie edition changed.",
        )
        return phase, position

    phase, _ = await inspect()
    now = time.time()
    check(
        phase == "Playing" and goal - now > 25 and now >= zero, "Waiting for playback."
    )
    field = tv.metadata.get(Protocol.MRP).psm.playing.metadata_field
    reading = drift_sample(q, field, phase, now, precise=True)
    check(reading is not None, "Waiting for playback timing.")
    for buffer in (3, 6):
        now = time.time()
        if buffer == 3 and 1.2 <= reading[0] / 1000 - lead <= 4:
            paused = await wait_for_pause(tv, title)
        else:
            target = math.ceil(now - zero + lead + buffer)
            check(0 <= target < q["cue"], "Too close to the scene to adjust.")
            paused = await settled_pause(tv, q, target)
            if paused is None:
                await inspect()
                continue
        check(
            paused is not None and math.isfinite(paused) and 0 <= paused < q["cue"],
            "Check the pause on Apple TV.",
        )
        when = zero + paused - lead
        if when < time.time() + 0.15 or when > time.time() + buffer + 3:
            await inspect()
            continue
        check(when < goal, "Too close to the scene to adjust.")
        try:
            await wait_for_time(when - 0.1)
        except MissedWindow:
            continue
        phase, current = await inspect()
        check(
            phase == "Paused" and current is not None and abs(current - paused) < 0.005,
            "Playback changed. Check Apple TV.",
        )
        try:
            q["_playSent"] = await timed_play(tv, zero + current - lead)
        except MissedWindow:
            continue
        q["_playPosition"] = current
        q["_restart"] = True
        return
    raise ValueError("Apple TV missed the restart. Check the paused movie.")


async def correct_live(tv, q):
    """Rejoin the running timeline without sending transport toggles."""

    clock = q.get("_clock")

    async def sample():
        _, state, position, length = await read(
            tv, q["title"], duration=q.get("duration")
        )
        check(
            not q.get("_service") or service(tv) == q["_service"],
            "Streaming app changed.",
        )
        check(
            not length or not q.get("duration") or abs(length - q["duration"]) <= 1,
            "Movie edition changed.",
        )
        field = tv.metadata.get(Protocol.MRP).psm.playing.metadata_field
        if clock and state == "Playing" and field("playbackRate") == 0:
            field = await clock.fields(tv, q)
            if field("playbackRate") == 1:
                position = (
                    field("elapsedTime")
                    + time.time()
                    - (field("elapsedTimeTimestamp") + 978307200)
                )
        stamp = field("elapsedTimeTimestamp")
        check(
            state == "Playing"
            and field("playbackRate") == 1
            and position is not None
            and math.isfinite(position)
            and stamp
            and math.isfinite(stamp),
            "Waiting for normal playback.",
        )
        return position, stamp + 978307200

    def ideal(now):
        return q["cue"] + (now - q["goal"])

    position, stamp = await sample()
    now = time.time()
    check(
        -0.1 <= now - stamp <= 30 and q["goal"] - now > 25 and ideal(now) >= 0,
        "Waiting for fresh timing.",
    )
    error = position - ideal(now)
    if abs(error) * 1000 <= q.get("tolerance", 20):
        return
    if q.get("_coarse"):
        if abs(error) < 1:
            return
        # Wait for the running timeline to cross a whole second, then seek once.
        target = math.floor(ideal(now)) + 1
        when = q["goal"] - q["cue"] + target
        check(q["goal"] - when > 25, "Too close to the scene to adjust.")
        await wait_for_time(when)
        current, previous = await sample()
        check(
            abs(time.time() - previous) <= 30 and service(tv) == q.get("_service"),
            "Player changed. Check playback.",
        )
        if abs(current - ideal(time.time())) < 1:
            return
        await tv.remote_control.set_position(target)
        for _ in range(40):
            await asyncio.sleep(0.075)
            current, updated = await sample()
            if updated != previous and abs(current - ideal(time.time())) < 1:
                return
        raise ValueError("Couldn’t confirm a whole-second adjustment. Check playback.")
    # Small corrections can be ignored. Use the first jump to measure the
    # time between requesting a seek and the player anchoring its new clock.
    delays = q.setdefault("_seekDelays", [])
    if (
        abs(error) < 1
        and tv.metadata.get(Protocol.MRP).psm.playing.metadata_field("playbackRate")
        == 1
    ):
        away = position - 1.5 if position >= 2 else position + 1.5
        await tv.remote_control.set_position(round(away, 3))
        for _ in range(24):
            await asyncio.sleep(0.05)
            current, updated = await sample()
            if updated != stamp and abs(current - away - (time.time() - now)) < 1:
                delays.append(min(0.9, max(0, time.time() - now - (current - away))))
                break
    _, previous = await sample()
    sent = time.time()
    target = ideal(sent) + (statistics.median(delays[-3:]) if delays else 0)
    check(0 <= target < q["cue"], "Too close to the scene to adjust.")
    await tv.remote_control.set_position(round(target, 3))
    for _ in range(40):
        await asyncio.sleep(0.075)
        current, updated = await sample()
        if updated != previous and abs(current - ideal(time.time())) < 1:
            delays.append(min(0.9, max(0, time.time() - sent - (current - target))))
            del delays[:-3]
            return
    raise ValueError("Couldn’t verify the adjustment. Monitoring continues.")


async def track_playback(q, tv=None):
    goal = q["goal"]
    sent = q.get("_playSent")
    candidate = None
    clock = PlaybackClock()
    fractional = False
    # Allow for floating-point subtraction at Unix timestamp precision.
    frame_ms = 1000 / q.get("fps", 24000 / 1001) + 0.0005
    if goal <= time.time():
        return
    owns_connection = tv is None
    streak = 0
    previous = None
    try:
        if owns_connection:
            tv = await asyncio.wait_for(
                connect(
                    q["host"], Protocol.AirPlay, q.get("identifier"), allow_pair=False
                ),
                12,
            )
        link = PlaybackLink()
        tv.listener = link
        last_remaining = None
        arrival = None
        while (remaining := goal - time.time()) > -5:
            if arrival is not None:
                break
            if link.lost:
                raise ConnectionError
            sample = None
            waiting = "Waiting for Apple TV…"
            phase = None
            age = 0
            estimated = False
            try:
                player = await asyncio.wait_for(tv.metadata.playing(), 2)
                if q.get("_service") and service(tv) != q["_service"]:
                    waiting = "Return to the original streaming app."
                    raise ValueError("Player changed.")
                check_break(tv, player, q["title"], q.get("duration"))
                waiting = "Open the selected movie on Apple TV."
                if (player.title or "").strip().casefold() == q[
                    "title"
                ].strip().casefold() and (
                    not q.get("duration")
                    or not player.total_time
                    or abs(player.total_time - q["duration"]) <= 1
                ):
                    field = tv.metadata.get(Protocol.MRP).psm.playing.metadata_field
                    phase = player.device_state.name
                    # The existing session may still cache the pre-Play pause.
                    if (
                        phase == "Paused"
                        and "_playPosition" in q
                        and time.time() - q["_playSent"] < 1.5
                    ):
                        await asyncio.sleep(0.1)
                        continue
                    waiting = (
                        "Waiting for the player clock…"
                        if phase == "Playing"
                        else "Waiting for playback…"
                    )
                    if phase == "Playing":
                        field = await clock.fields(tv, q)
                    else:
                        clock = PlaybackClock()
                    reading = (
                        drift_sample(q, field, phase, time.time(), precise=True)
                        if phase == "Playing"
                        else None
                    )
                    if reading is not None:
                        fractional = fractional or not whole(field("elapsedTime"))
                        ms, age = reading
                        estimated = field("playbackRate") == 0
                        if time.time() - age >= q.get("_playSent", 0) - 0.1:
                            sample = round(ms)
            except BreakDetected as error:
                emit("interrupted", text=str(error))
                return
            except (AttributeError, TypeError, ValueError, TimeoutError):
                pass
            measurement = {}
            if sample is not None and "_playPosition" in q:
                startup = startup_delay(q, field, time.time())
                if startup is not None:
                    origin = q.pop("_playPosition")
                    key = "restartMS" if q.pop("_restart", False) else "startupMS"
                    measurement[key] = startup * 1000
                    if origin > 0 and q.get("learnStart"):
                        starts = q.setdefault(
                            "_sessionStarts", list(q.get("recentStarts", []))
                        )
                        starts.append(startup * 1000)
                        del starts[:-7]
                        if len(starts) >= 3:
                            q["_liveLead"] = statistics.median(starts) / 1000
            coarse = sample is not None and not fractional
            q["_coarse"] = coarse
            threshold = 1000 if coarse else frame_ms
            if coarse:
                sample = round(sample / 1000) * 1000 if abs(ms) >= 1000 else 0
            manual = q.pop("_correct", False)
            automatic = False
            if sent is not None:
                now = time.time()
                if manual or now - sent >= 8 or goal - now <= 25 or phase == "Paused":
                    sent = None
                elif estimated or sample is None or now - age < sent - 0.1:
                    candidate = None
                elif abs(ms) <= threshold:
                    sent = None
                elif candidate is None:
                    candidate = ms
                else:
                    # Confirm the same direction before disturbing playback.
                    automatic = candidate * ms > 0
                    sent = None
            if manual or automatic:
                if automatic:
                    emit("autoFix", offset=sample)
                if phase == "Paused":
                    emit("corrected")
                    emit("drift", phase="Paused", offset=None, correctable=False)
                    previous = last_remaining = None
                    streak = 0
                    continue
                try:
                    check(
                        sample is not None
                        and player.device_state.name == "Playing"
                        and (manual == "estimate" or (not estimated and age <= 30)),
                        "No fresh playback reading. Monitoring continues.",
                    )
                    plan = q
                    if automatic:
                        plan = {
                            **q,
                            "tolerance": threshold,
                            "_seekDelays": q.setdefault("_seekDelays", []),
                        }
                    plan["_clock"] = clock
                    if manual:
                        await asyncio.wait_for(timed_fix(tv, plan), 20)
                        clock = PlaybackClock()
                    else:
                        await asyncio.wait_for(correct_live(tv, plan), 8)
                    emit("corrected")
                except BreakDetected as error:
                    emit("interrupted", text=str(error))
                    return
                except ValueError as error:
                    emit("corrected", text=str(error))
                except Exception:
                    emit(
                        "corrected",
                        text="Couldn’t adjust playback. Monitoring continues.",
                    )
                streak = 0
                previous = last_remaining = None
                continue
            # Positive drift means the movie is ahead, hence the scene arrives early.
            if sample is not None and player.device_state.name == "Playing":
                until_cue = goal - time.time() - sample / 1000
                if (
                    arrival is None
                    and last_remaining is not None
                    and last_remaining > 0
                    and -1.5 <= until_cue <= 0
                ):
                    arrival = sample
                    emit(
                        "arrival",
                        offset=sample,
                        projected=estimated or age > 30,
                        **({"coarse": True} if coarse else {}),
                    )
                last_remaining = until_cue
            else:
                last_remaining = None
            if arrival is not None:
                break
            # A recommendation is a manual choice. Projected samples can
            # qualify here, but never trigger the automatic seek above.
            if sample is not None and (
                abs(sample) >= 1000
                if coarse
                else abs(sample) > max(frame_ms, q.get("tolerance", 20))
            ):
                streak = (
                    streak + 1 if previous is not None and previous * sample > 0 else 1
                )
            else:
                streak = 0
            previous = sample
            emit(
                "drift",
                offset=sample,
                phase=phase,
                projected=estimated or age > 30,
                coarse=coarse,
                **measurement,
                text=waiting
                if sample is None and phase != "Paused"
                else "Estimated at normal speed"
                if estimated
                else None,
                correctable=streak >= 3 and goal - time.time() > 25,
            )
            await asyncio.sleep(
                0.15
                if sent is not None
                else 0.2
                if sample is None
                else min(1, remaining)
                if remaining > 0
                else 0.2
            )
    except Exception:
        emit("drift", offset=None, correctable=False)
        raise ValueError(
            "Playback monitoring disconnected. Check the movie on Apple TV."
        )
    finally:
        if owns_connection and tv is not None:
            tv.close()
    emit(
        "info",
        text="Scene reached." if arrival is not None else "Couldn’t verify scene time.",
    )


class EditorUpdates:
    def __init__(self):
        self.changed = asyncio.Event()

    def playstatus_update(self, updater, playing):
        self.changed.set()

    def playstatus_error(self, updater, error):
        self.changed.set()


class WholeSecondPosition(ValueError):
    """Two fractional seeks returned only whole seconds."""


async def step_frame(tv, request, cursor=None):
    expected = request["title"].strip()
    direction = request["frameStep"]
    fps = request["fps"]
    check(expected and direction in (-1, 1) and 1 <= fps <= 240, "Invalid frame step.")
    title, state, x, length = await read(tv, expected)
    check(
        state == "Paused"
        and x is not None
        and math.isfinite(x)
        and abs(x - request["position"]) < 0.002,
        "The player moved. Pause and try again.",
    )
    check(
        not request.get("duration")
        or not length
        or abs(request["duration"] - length) <= 1,
        "The movie runtime changed. Check the edition.",
    )
    origin = x
    if cursor and cursor[0] == title and cursor[1] == x and cursor[3] == fps:
        origin = cursor[2]
    precise = origin + direction / fps
    target = round(precise, 3)
    end = length or request.get("duration") or math.inf
    check(0 <= target < end, "Reached the edge of the movie.")
    # tvOS can ignore small seeks. Move clear of both frames first.
    away = min(x, target) - 1.5
    if away < 0:
        away = max(x, target) + 1.5
    check(away < end, "This clip is too short for frame steps.")
    interval = 1 / fps
    # Permit small timestamp rounding, never a stationary or two-frame step.
    tolerance = min(0.006, interval * 0.25)
    seek = target
    try:
        for attempt in range(2):
            await tv.remote_control.set_position(away)
            intermediate = await pause_preview(tv, title, away, True, step=True)
            await tv.remote_control.set_position(seek)
            actual = await pause_preview(tv, title, seek, True, step=True)
            error = precise - actual
            moved = (actual - x) * direction
            if abs(error) <= tolerance and interval / 2 < moved < 1.5 * interval:
                return title, actual, precise, fps
            if (
                actual == x == round(x)
                and intermediate == round(intermediate)
                and intermediate != x
                and abs(away - intermediate) > 0.1
            ):
                raise WholeSecondPosition
            # Bias the retry toward the intended frame without crossing its midpoint.
            if attempt or abs(error) > 1.5 * interval:
                break
            bias = max(-0.4 * interval, min(error, 0.4 * interval))
            seek = round(precise + bias, 3)
            if seek == target or not 0 <= seek < end:
                break
    except (WholeSecondPosition, BreakDetected):
        raise
    except BaseException:
        await tv.remote_control.pause()
        raise
    if abs(actual - x) < 0.001:
        raise ValueError(
            "Apple TV reported the same time. Check the fps or use the remote."
        )
    raise ValueError(
        "Apple TV landed at a different time. Check the fps and the picture."
    )


async def watch_player(q, reader):
    automatic = q["mode"] == "auto"
    tv = await asyncio.wait_for(
        connect(q["host"], Protocol.AirPlay, q.get("identifier"), automatic=automatic),
        9 if automatic else 125,
    )
    incoming = None
    try:
        link = PlaybackLink()
        tv.listener = link
        updates = EditorUpdates()
        clock = EditorClock()
        try:
            tv.push_updater.listener = updates
            tv.push_updater.start()
        except Exception:
            pass  # Polling remains available for players without push support.
        previous = None
        cursor = None
        idle = False
        incoming = asyncio.create_task(reader.readline())
        while not link.lost:
            try:
                updates.changed.clear()
                title, state, pos, length = await asyncio.wait_for(
                    read(tv, clock=clock), 3
                )
                if state in ("Playing", "Paused"):
                    idle = False
                    if pos is not None and not math.isfinite(pos):
                        pos = None
                    app_id = service(tv)
                    snapshot = (title, state, pos, length, app_id)
                    if previous != snapshot:
                        emit(
                            "movie",
                            name=title,
                            **({"service": app_id} if app_id else {}),
                            phase=state,
                            position=pos,
                            duration=length,
                        )
                        previous = snapshot
                else:
                    raise ValueError("Open a movie to start tracking.")
            except BreakDetected as error:
                if not idle:
                    emit("break", text=str(error))
                idle = True
                previous = cursor = None
            except (ValueError, AttributeError):
                if not idle:
                    emit("idle")
                idle = True
                previous = None
            changed = asyncio.create_task(updates.changed.wait())
            try:
                await asyncio.wait(
                    [incoming, changed],
                    timeout=0.25 if idle else 0.02,
                    return_when=asyncio.FIRST_COMPLETED,
                )
            finally:
                changed.cancel()
            if not incoming.done():
                continue
            try:
                line = incoming.result()
            except TimeoutError:
                incoming = asyncio.create_task(reader.readline())
                continue
            if not line:
                return
            incoming = asyncio.create_task(reader.readline())
            request = json.loads(line)
            if "frameStep" in request:
                try:
                    cursor = await step_frame(tv, request, cursor)
                    emit("stepped", position=cursor[1])
                except WholeSecondPosition:
                    cursor = None
                    emit(
                        "wholeSeconds",
                        position=request["position"]
                        + request["frameStep"] / request["fps"],
                    )
                except ValueError as error:
                    cursor = None
                    emit("stepFailed", text=str(error))
                previous = None
        raise ValueError("Player disconnected.")
    finally:
        if incoming is not None:
            incoming.cancel()
        tv.close()


async def run(q):
    mode = q["mode"]
    if mode == "scan":
        loop = asyncio.get_running_loop()
        searches = [pyatv.scan(loop, timeout=4)]
        hosts = set(q.get("savedHosts", []))
        if q.get("host"):
            hosts.add(q["host"])
        if hosts:
            searches.append(direct_discovery(loop, hosts))
        seen = {}
        successes = 0
        for response in asyncio.as_completed(searches):
            try:
                devices = await response
            except Exception:
                continue
            successes += 1
            for tv in devices:
                address = str(tv.address)
                if (
                    tv.device_info.operating_system == OperatingSystem.TvOS
                    and tv.get_service(Protocol.Companion)
                ):
                    try:
                        local_ip(address)
                    except ValueError:
                        continue
                    # A normal advertisement can be cached. It never proves wakefulness.
                    power = "asleep" if tv.deep_sleep is True else "unknown"
                    if address in seen and (
                        seen[address] == "asleep" or power == "unknown"
                    ):
                        continue
                    seen[address] = power
                    emit(
                        "found",
                        name=tv.name,
                        host=address,
                        identifier=identity(tv),
                        power=power,
                    )
        check(
            successes > 0,
            "Couldn’t check the network. Check Local Network access and try again.",
        )
        return
    host = q["host"] = await resolve(q["host"])
    if mode in ("auto", "watch"):
        reader = asyncio.StreamReader()
        transport, _ = await asyncio.get_running_loop().connect_read_pipe(
            lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer
        )
        try:
            await watch_player(q, reader)
        finally:
            transport.close()
        return
    if mode == "calibrate":
        tv = await connect(host, Protocol.AirPlay, q.get("identifier"))
        try:
            await calibrate(tv, q)
        finally:
            tv.close()
        return
    if mode == "preview":
        check(q["title"].strip(), "Choose a movie first.")
        actual = await prepare(q, False)
        rounded = whole(actual) and 0.002 < abs(actual - q["cue"]) < 1
        emit(
            "previewed",
            position=actual,
            offset=round((actual - q["cue"]) * 1000),
            **({"coarse": True} if rounded else {}),
        )
        return
    if mode == "read":
        await prepare(q, False)
        return
    if mode in ("arm", "demo"):
        check(q["title"].strip(), "Choose a movie first.")
        x = await prepare(q, mode != "demo")
        when = time.time() + 10 if mode == "demo" else q["start"] + x
        if when > time.time():
            emit("plan", position=x, when=when)
        if when - time.time() > 30:
            try:
                await wait_for_time(when - 15)
            except MissedWindow:
                # The preflight can run late. Re-read the actual player now.
                pass
            x = await prepare(q, True)
            when = q["start"] + x
            emit("plan", position=x, when=when)
    if mode == "connect":
        # Pair the playback clock before saving the control connection.
        clock_tv = await connect(
            host, Protocol.AirPlay, q.get("identifier"), announce=False
        )
        clock_tv.close()
    try:
        tv = await connect(host, expected=q.get("identifier"))
    except (ProtocolError, TimeoutError) as error:
        # Retry only the handshake. A timed-out Play may already have run.
        if mode != "arm" or not (
            isinstance(error, TimeoutError) or isinstance(error.__cause__, TimeoutError)
        ):
            raise
        emit("info", text="Reconnecting to Apple TV…")
        await asyncio.sleep(0.5)
        tv = await connect(host, expected=q.get("identifier"), allow_pair=False)
    try:
        if mode == "connect":
            return
        if mode == "pause":
            await tv.remote_control.pause()
            emit("info", text="Pause acknowledged.")
        elif mode == "test":
            await measure_replies(tv)
        elif mode in ("arm", "demo"):
            try:
                if mode != "demo":
                    if when <= time.time():
                        raise MissedWindow("Start time passed.")
                    x, when = await verify_start(tv, q, x)
                start = await timed_play(tv, when)
            except MissedWindow:
                if mode == "demo":
                    raise
                # Re-cue once if the timer or connection missed the deadline.
                tv.close()
                x = await prepare(q, True, buffer=8)
                tv = await connect(host, expected=q.get("identifier"), allow_pair=False)
                when = q["start"] + x
                check(
                    when > time.time(),
                    "Apple TV took too long to sync. Try a later scene time.",
                )
                emit("plan", position=x, when=when)
                x, when = await verify_start(tv, q, x)
                start = await timed_play(tv, when)
            emit(
                "played",
                position=x,
                text=f"Play sent {(start - when) * 1000:+.2f} ms from plan · reply {(time.time() - start) * 1000:.1f} ms",
            )
            if mode == "demo":
                await asyncio.sleep(8)
                await tv.remote_control.pause()
                emit("info", text="Rehearsal complete. Movie paused.")
            else:
                q["_playSent"] = start
                q["_playPosition"] = x
                await track_playback(q, tv)
    finally:
        tv.close()


async def main():
    q = json.loads(sys.stdin.readline())
    task = asyncio.create_task(run(q))
    watcher = None
    if q["mode"] in ("arm", "demo") and q.get("host", "").replace(".", "").isdigit():
        watcher = asyncio.create_task(monitor(q["host"]))
    loop = asyncio.get_running_loop()

    def cancel_once():
        if not task.cancelling() and not q.get("_restoring"):
            task.cancel()

    loop.add_signal_handler(signal.SIGTERM, cancel_once)
    # The parent owns the writer. EOF cancels a timer even after a crash.
    if q["mode"] not in ("auto", "watch") and not sys.stdin.isatty():

        def command():
            data = os.read(sys.stdin.fileno(), 4096)
            if not data:
                loop.remove_reader(sys.stdin.fileno())
                cancel_once()
            elif q["mode"] == "calibrate" and b"cancel" in data.splitlines():
                cancel_once()
            elif q["mode"] == "arm" and b"correct-estimate" in data.splitlines():
                q["_correct"] = "estimate"
            elif q["mode"] == "arm" and b"correct" in data.splitlines():
                q["_correct"] = True

        loop.add_reader(sys.stdin.fileno(), command)
    try:
        timeout = None if q["mode"] in ("auto", "watch") else 130
        if q["mode"] == "calibrate" and q.get("full"):
            timeout = 300
        if q["mode"] == "connect":
            timeout = 230
        if q["mode"] == "arm":
            timeout = max(
                timeout, q.get("start", 0) - time.time() + q.get("cue", 0) + 130
            )
        await asyncio.wait_for(task, timeout)
        emit("done")
    except asyncio.CancelledError:
        if q["mode"] == "calibrate":
            emit("done")
    except ValueError as e:
        emit("error", text=str(e))
    except asyncio.TimeoutError:
        emit("error", text="Apple TV took too long. Wake it and retry.")
    except Exception as e:
        emit(
            "error",
            text="Couldn’t communicate with Apple TV. Check its network or reconnect. ("
            + type(e).__name__
            + ")",
        )

    finally:
        if watcher:
            watcher.cancel()
            await asyncio.gather(watcher, return_exceptions=True)


if __name__ == "__main__":
    asyncio.run(main())
