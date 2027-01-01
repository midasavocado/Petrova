import asyncio
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock, patch
import time
import remote


class RemoteTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tv = MagicMock()
        self.player = SimpleNamespace(
            title="Example",
            device_state=SimpleNamespace(name="Paused"),
            position=0,
            total_time=7200,
        )
        self.tv.metadata.playing = AsyncMock(return_value=self.player)
        self.elapsed = self.tv.metadata.get.return_value.psm.playing.metadata_field
        self.elapsed.return_value = 0.0
        self.tv.remote_control = AsyncMock()
        self.tv.remote_control.get = MagicMock(return_value=None)
        self.q = dict(
            mode="arm",
            title="Example",
            cue=500,
            duration=7200,
            host="10.2.3.4",
            start=time.time() + 15,
        )
        for mock in [
            patch.object(remote, "connect", AsyncMock(return_value=self.tv)),
            patch("asyncio.sleep", AsyncMock()),
            patch.object(remote, "emit"),
        ]:
            mock.start()
            self.addCleanup(mock.stop)

    async def test_regular_program_needs_no_service_prompt(self):
        for app in ["com.amazon.aiv.AIVApp", "another.player"]:
            self.tv.metadata.app.identifier = app
            self.assertEqual(await remote.prepare(self.q.copy(), True), 0)

    async def test_ad_label_and_short_substitution(self):
        self.player.title = "Ad 1 of 2"
        self.player.total_time = 30
        with self.assertRaisesRegex(remote.BreakDetected, "Ad detected"):
            await remote.read(self.tv)
        self.player.title = "Example"
        with self.assertRaisesRegex(remote.BreakDetected, "short clip"):
            await remote.prepare(self.q, True)
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.set_position.assert_not_called()
        self.assertEqual((await remote.read(self.tv))[0], "Example")

    async def test_ad_stops_queued_correction(self):
        self.q.update(goal=time.time() + 60, _correct=True)
        self.player.device_state.name = "Playing"
        self.tv.features.get_feature.return_value.state = (
            remote.FeatureState.Unavailable
        )
        await remote.track_playback(self.q)
        self.assertEqual(remote.emit.call_args.args, ("interrupted",))
        self.tv.remote_control.set_position.assert_not_called()
        self.tv.remote_control.pause.assert_not_called()

    async def test_pair_both_services_before_saving(self):
        self.q.update(mode="connect", identifier="tv")
        await remote.run(self.q)
        clock, control = remote.connect.await_args_list
        self.assertEqual(clock.args, (self.q["host"], remote.Protocol.AirPlay, "tv"))
        self.assertFalse(clock.kwargs["announce"])
        self.assertEqual(control.kwargs, {"expected": "tv"})
        self.assertEqual(self.tv.close.call_count, 2)

    async def test_other_movie(self):
        self.player.title = "Different movie"
        with self.assertRaisesRegex(ValueError, "Navigate to “Example”"):
            await remote.prepare(self.q, True)
        self.tv.remote_control.pause.assert_not_called()

    async def test_runtime(self):
        self.player.total_time = 7300
        with self.assertRaises(ValueError):
            await remote.prepare(self.q, True)
        self.tv.remote_control.set_position.assert_not_called()

    async def test_changed_position(self):
        self.elapsed.side_effect = [0, 1]
        with self.assertRaises(ValueError):
            await remote.prepare(self.q, False)

    async def test_catchup_uses_actual_position(self):
        self.q.update(mode="arm", start=time.time() - 300)
        readings = iter([0, 0] + [306.125] * 24)
        self.elapsed.side_effect = lambda key: (
            next(readings) if key == "elapsedTime" else 0
        )
        with patch("remote.time.time", return_value=self.q["start"] + 300):
            self.assertEqual(await remote.prepare(self.q, True), 306.125)
        self.tv.remote_control.set_position.assert_awaited_once_with(305)

    async def test_play(self):
        with (
            patch.object(remote, "wait_for_time", AsyncMock()) as wait,
            patch.object(remote, "track_playback", AsyncMock()) as track,
        ):
            await remote.run(self.q)
            wait.assert_awaited_once_with(self.q["start"])
            track.assert_awaited_once_with(self.q, self.tv)
            self.tv.remote_control.play.assert_awaited_once()

    async def test_control_handshake_timeout_retries_before_play(self):
        error = remote.ProtocolError("Command _systemInfo failed")
        error.__cause__ = TimeoutError()
        remote.connect.side_effect = [self.tv, error, self.tv]
        with (
            patch.object(remote, "wait_for_time", AsyncMock()),
            patch.object(remote, "track_playback", AsyncMock()),
        ):
            await remote.run(self.q)
        self.assertEqual(remote.connect.await_count, 3)
        self.assertFalse(remote.connect.await_args.kwargs["allow_pair"])
        self.tv.remote_control.play.assert_awaited_once()

    async def test_play_timeout_never_reissues_play(self):
        self.tv.remote_control.play.side_effect = TimeoutError()
        with (
            patch.object(remote, "wait_for_time", AsyncMock()),
            self.assertRaises(TimeoutError),
        ):
            await remote.run(self.q)
        self.tv.remote_control.play.assert_awaited_once()

    async def test_final_preflight_retimes_half_second_pause_change(self):
        self.q.update(_service="app", start=1000)
        self.tv.metadata.app.identifier = "app"
        self.elapsed.side_effect = {"elapsedTime": 123.875, "playbackRate": 0}.get
        with patch("remote.time.time", return_value=1123):
            self.assertEqual(
                await remote.verify_start(self.tv, self.q, 123.375), (123.875, 1123.875)
            )
            self.player.device_state.name = "Playing"
            with self.assertRaises(remote.MissedWindow):
                await remote.verify_start(self.tv, self.q, 123.375)
            self.tv.metadata.app.identifier = "another"
            with self.assertRaisesRegex(ValueError, "Streaming app"):
                await remote.verify_start(self.tv, self.q, 123.375)
        self.tv.remote_control.play.assert_not_called()

    async def test_deadline(self):
        with self.assertRaises(ValueError):
            await remote.wait_for_time(time.time() - 10)

    async def test_timer_rechecks_wall_clock_after_a_backward_step(self):
        with (
            patch(
                "remote.time.time",
                side_effect=[99.9995, 99.998, 99.997, 99.999, 100.0, 100.0, 100.0],
            ),
            patch("remote.time.monotonic", side_effect=[1, 1.01, 2, 2.01]),
        ):
            await remote.wait_for_time(100)

    async def test_missed_dispatch_replans_before_sending_once(self):
        self.q.update(start=1001)
        with (
            patch("remote.time.time", return_value=1000),
            patch.object(remote, "prepare", AsyncMock(side_effect=[0, 8])) as cue,
            patch.object(
                remote,
                "wait_for_time",
                AsyncMock(side_effect=[remote.MissedWindow(), None]),
            ),
            patch.object(remote, "track_playback", AsyncMock()),
        ):
            await remote.run(self.q)
        self.assertEqual(cue.await_count, 2)
        self.assertEqual(self.q["_playPosition"], 8)
        self.tv.remote_control.play.assert_awaited_once()

    async def test_rehearsal(self):
        self.q.update(mode="demo")
        with patch.object(remote, "wait_for_time", AsyncMock()):
            await remote.run(self.q)
            self.tv.remote_control.play.assert_awaited_once()
            self.tv.remote_control.pause.assert_awaited_once()

    async def test_read_is_passive(self):
        self.q.update(mode="read")
        await remote.run(self.q)
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.set_position.assert_not_called()

    def test_resume_does_not_count_paused_time(self):
        clock = remote.EditorClock()
        self.assertEqual(clock.position("Film", "Paused", 40, 123, 0, 40, 0), 40)
        self.assertEqual(clock.position("Film", "Playing", 40, 123, 1, 45, 5), 40)
        self.assertEqual(clock.position("Film", "Playing", 40, 123, 1, 46, 6), 41)
        self.assertEqual(clock.position("Film", "Paused", 41, 129, 0, 41, 6.05), 41)
        self.assertEqual(clock.position("Film", "Playing", 41, 129, 1, 52, 17), 41)
        self.assertEqual(clock.position("Other", "Playing", 10, 140, 1, 12, 20), 12)

    async def test_live_player_updates_without_playback_commands(self):
        self.q["mode"] = "auto"
        self.player.device_state.name = "Playing"
        self.elapsed.side_effect = {
            "elapsedTime": 42.125,
            "elapsedTimeTimestamp": 1800000000 - 978307200,
            "playbackRate": 1,
        }.get
        reader = MagicMock()
        reader.readline = AsyncMock(side_effect=[TimeoutError(), b""])
        with patch("remote.time") as timer:
            timer.time.side_effect = [1800000000.25, 1800000000.5]
            timer.monotonic.side_effect = [1, 1.25]
            await remote.watch_player(self.q, reader)
        self.assertEqual(
            [e.kwargs["position"] for e in remote.emit.call_args_list], [42.375, 42.625]
        )
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.play.assert_not_called()
        self.tv.remote_control.set_position.assert_not_called()
        remote.connect.assert_awaited_once()

    async def test_short_play_pause_updates_editor(self):
        self.q["mode"] = "auto"
        reader = MagicMock()
        reader.readline = AsyncMock(
            side_effect=[TimeoutError(), TimeoutError(), TimeoutError(), b""]
        )
        states = [
            ("Paused", 32.186),
            ("Playing", 32.186),
            ("Paused", 32.186),
            ("Paused", 32.269),
        ]
        with patch.object(
            remote,
            "read",
            AsyncMock(
                side_effect=[("Example", phase, pos, 7200) for phase, pos in states]
            ),
        ):
            await remote.watch_player(self.q, reader)
        self.assertEqual(
            [
                (call.kwargs["phase"], call.kwargs["position"])
                for call in remote.emit.call_args_list
            ],
            states,
        )

    async def test_live_movie_opens_after_editor(self):
        self.q["mode"] = "auto"
        reader = MagicMock()
        reader.readline = AsyncMock(side_effect=[TimeoutError(), b""])
        with patch.object(
            remote,
            "read",
            AsyncMock(
                side_effect=[ValueError("idle"), ("Movie", "Paused", 4.125, 7500)]
            ),
        ):
            await remote.watch_player(self.q, reader)
        self.assertEqual(
            [e.args[0] for e in remote.emit.call_args_list], ["idle", "movie"]
        )
        self.assertEqual(remote.emit.call_args.kwargs["position"], 4.125)

    async def test_step_roundtrip(self):
        request = dict(
            title="Example", frameStep=1, fps=24, position=5486.416, duration=7200
        )
        self.elapsed.side_effect = lambda key: (
            request["position"] if key == "elapsedTime" else 0
        )
        with patch.object(
            remote,
            "pause_preview",
            AsyncMock(side_effect=[5484.916, 5486.458, 5484.916, 5486.416]),
        ):
            cursor = await remote.step_frame(self.tv, request)
            self.assertEqual(cursor[1], 5486.458)
            request.update(position=cursor[1], frameStep=-1)
            result = await remote.step_frame(self.tv, request, cursor)
            self.assertEqual(result[1], 5486.416)
        self.assertEqual(
            [c.args[0] for c in self.tv.remote_control.set_position.await_args_list],
            [5484.916, 5486.458, 5484.916, 5486.416],
        )
        self.tv.remote_control.play.assert_not_called()

    async def test_step_rejects_movement_and_edges(self):
        for pos, direction in [(0, -1), (5, 1)]:
            with self.assertRaises(ValueError):
                await remote.step_frame(
                    self.tv,
                    dict(title="Example", frameStep=direction, fps=24, position=pos),
                )
        self.tv.remote_control.set_position.assert_not_called()

    async def test_step_rejects_unchanged_position(self):
        with patch.object(
            remote, "pause_preview", AsyncMock(side_effect=[1.542, 0, 1.542, 0])
        ):
            with self.assertRaisesRegex(ValueError, "same time"):
                await remote.step_frame(
                    self.tv, dict(title="Example", frameStep=1, fps=24, position=0)
                )

    async def test_whole_second_player(self):
        self.elapsed.side_effect = {"elapsedTime": 3517}.get
        for fps in (24000 / 1001, 60):
            request = {"title": "Example", "position": 3517, "frameStep": 1, "fps": fps}
            with (
                patch.object(
                    remote, "pause_preview", AsyncMock(side_effect=[3516, 3517])
                ),
                self.assertRaises(remote.WholeSecondPosition),
            ):
                await remote.step_frame(self.tv, request)
        self.tv.remote_control.play.assert_not_called()

    async def test_sixty_fps_retry(self):
        request = {"title": "Example", "position": 0, "frameStep": 1, "fps": 60}
        with patch.object(
            remote, "pause_preview", AsyncMock(side_effect=[1.517, 0, 1.517, 0.017])
        ):
            result = await remote.step_frame(self.tv, request)
        self.assertEqual(result[1], 0.017)
        self.assertEqual(self.tv.remote_control.set_position.await_args.args, (0.023,))

    async def test_editor_ignores_old_transport_requests(self):
        self.q["mode"] = "watch"
        reader = MagicMock()
        reader.readline = AsyncMock(
            side_effect=[b'{"advanceMs":100}', b'{"seek":4}', b""]
        )
        self.elapsed.return_value = 10.125
        await remote.watch_player(self.q, reader)
        remote.emit.assert_called_once_with(
            "movie", name="Example", phase="Paused", position=10.125, duration=7200
        )
        self.tv.remote_control.play.assert_not_called()
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.set_position.assert_not_called()

    async def test_monitor(self):
        probe = MagicMock()
        probe.communicate = AsyncMock(return_value=(b"64 bytes: time=4.123 ms", None))
        with (
            patch("asyncio.create_subprocess_exec", AsyncMock(return_value=probe)),
            patch("asyncio.sleep", AsyncMock(side_effect=InterruptedError)),
        ):
            with self.assertRaises(InterruptedError):
                await remote.monitor("10.2.3.4")
        remote.emit.assert_called_with("ping", position=4.123, median=4.123)

    async def test_rewind_before_start(self):
        readings = iter([600, 600] + [0] * 24)
        self.elapsed.side_effect = lambda key: (
            next(readings) if key == "elapsedTime" else 0
        )
        with (
            patch.object(remote, "wait_for_time", AsyncMock()) as wait,
            patch.object(remote, "track_playback", AsyncMock()),
        ):
            await remote.run(self.q)
            wait.assert_awaited_once_with(self.q["start"])
        self.tv.remote_control.set_position.assert_awaited_once_with(0)
        remote.emit.assert_any_call("info", text="Going to 00:00…")

    async def test_catchup_past_scene(self):
        self.q.update(start=900)
        readings = iter([600, 600] + [105.187] * 24)
        self.elapsed.side_effect = lambda key: (
            next(readings) if key == "elapsedTime" else 0
        )
        with (
            patch("remote.time.time", return_value=1000),
            patch.object(remote, "wait_for_time", AsyncMock()) as wait,
            patch.object(remote, "track_playback", AsyncMock()),
        ):
            await remote.run(self.q)
            wait.assert_awaited_once_with(1005.187)
        self.tv.remote_control.set_position.assert_awaited_once_with(105)

    async def test_slow_connection_replans_once(self):
        self.q.update(start=1001)
        readings = iter([0, 0, 0, 0] + [9] * 24)
        self.elapsed.side_effect = lambda key: (
            next(readings) if key == "elapsedTime" else 0
        )
        with (
            patch("remote.time.time", return_value=1000) as now,
            patch.object(remote, "wait_for_time", AsyncMock()) as wait,
            patch.object(remote, "track_playback", AsyncMock()),
        ):

            def connection(*args, **kwargs):
                if len(args) == 1:
                    now.return_value = 1002
                return self.tv

            remote.connect.side_effect = connection
            await remote.run(self.q)
            wait.assert_awaited_once_with(1010)
        self.tv.remote_control.play.assert_awaited_once()

    async def test_too_late(self):
        self.q.update(start=time.time() - 499)
        with self.assertRaisesRegex(ValueError, "Too little time"):
            await remote.run(self.q)
        self.tv.remote_control.set_position.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    async def test_preview_fractional_reports_actual(self):
        self.q.update(mode="preview", cue=12.345)
        positions = iter([600, 600] + [12.346] * 24)
        self.elapsed.side_effect = lambda key: (
            next(positions) if key == "elapsedTime" else 0
        )
        await remote.run(self.q)
        self.tv.remote_control.set_position.assert_awaited_once_with(12.345)
        self.tv.remote_control.play.assert_not_called()
        remote.emit.assert_called_with("previewed", position=12.346, offset=1)

    async def test_preview_pauses_immediately_and_catches_late_resume(self):
        self.q.update(mode="preview")
        before = ("Example", "Paused", 50, 7200)
        paused = ("Example", "Paused", 500, 7200)
        playing = ("Example", "Playing", 500, 7200)
        readings = [before, before] + [paused] * 22 + [playing] + [paused] * 11
        actions = []
        self.tv.remote_control.set_position.side_effect = lambda n: actions.append(
            "seek"
        )
        self.tv.remote_control.pause.side_effect = lambda: actions.append("pause")
        with (
            patch.object(remote, "read", AsyncMock(side_effect=readings)) as read,
            patch("asyncio.sleep", AsyncMock(side_effect=lambda s: actions.append(s))),
        ):
            await remote.run(self.q)
        self.assertEqual(actions[actions.index("seek") + 1], "pause")
        self.assertEqual(actions.count("pause"), 5)
        self.assertEqual(read.await_count, len(readings))
        self.tv.remote_control.play.assert_not_called()
        remote.emit.assert_called_with("previewed", position=500, offset=0)

    async def test_preview_already_paused_at_target(self):
        self.q.update(mode="preview")
        self.elapsed.side_effect = lambda key: 500 if key == "elapsedTime" else 0
        await remote.run(self.q)
        self.tv.remote_control.set_position.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    async def test_preview_holds_during_stale_paused_metadata(self):
        self.q.update(mode="preview")
        companion = AsyncMock()
        self.tv.remote_control.get.return_value = companion
        before = ("Example", "Paused", 50, 7200)
        paused = ("Example", "Paused", 500, 7200)
        rates = iter([0, 0, 0, 1] + [0] * 21)
        self.elapsed.side_effect = lambda key: next(rates)
        with patch.object(
            remote, "read", AsyncMock(side_effect=[before] * 4 + [paused] * 22)
        ):
            await remote.run(self.q)
        self.assertEqual(companion.pause.await_count, 3)
        companion.play.assert_not_called()
        remote.emit.assert_called_with("previewed", position=500, offset=0)

    async def test_preview_never_settles(self):
        self.q.update(mode="preview")
        before = ("Example", "Paused", 50, 7200)
        with patch.object(
            remote,
            "read",
            AsyncMock(
                side_effect=[before]
                + ([before] + [("Example", "Playing", 500, 7200)] * 40) * 3
            ),
        ):
            with self.assertRaisesRegex(ValueError, "confirm a paused scene"):
                await remote.run(self.q)
        self.tv.remote_control.play.assert_not_called()
        self.assertFalse(
            any(c.args[0] == "previewed" for c in remote.emit.call_args_list)
        )

    async def test_preview_waits_for_late_pause(self):
        self.q.update(mode="preview")
        playing = ("Example", "Playing", 490, 7200)
        paused = ("Example", "Paused", 492, 7200)
        target = ("Example", "Paused", 500, 7200)
        with patch.object(
            remote,
            "read",
            AsyncMock(side_effect=[playing] * 11 + [paused] + [target] * 24),
        ):
            await remote.run(self.q)
        self.tv.remote_control.set_position.assert_awaited_once_with(500)
        self.tv.remote_control.play.assert_not_called()
        remote.emit.assert_called_with("previewed", position=500, offset=0)

    async def test_preview_recovers_after_timeout_and_missed_seeks(self):
        self.q.update(mode="preview")
        remote.connect.side_effect = [TimeoutError(), self.tv]
        self.elapsed.side_effect = lambda key: 510 if key == "elapsedTime" else 0
        with patch.object(
            remote,
            "pause_preview",
            AsyncMock(side_effect=[500.03, 498.5, 499.98, 498.5, 500]),
        ):
            await remote.run(self.q)
        self.assertEqual(remote.connect.await_count, 2)
        self.assertEqual(
            [c.args[0] for c in self.tv.remote_control.set_position.await_args_list],
            [500, 498.5, 500, 498.5, 500],
        )
        remote.emit.assert_called_with("previewed", position=500, offset=0)

    async def test_preview_never_seeks_if_pause_unconfirmed(self):
        self.q.update(mode="preview")
        self.player.device_state.name = "Playing"
        with self.assertRaisesRegex(ValueError, "confirmed the pause"):
            await remote.run(self.q)
        self.tv.remote_control.set_position.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    async def test_preview_wrong_movie(self):
        self.q.update(mode="preview")
        self.player.title = "Wrong"
        with self.assertRaisesRegex(ValueError, "Navigate to “Example”"):
            await remote.run(self.q)
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.set_position.assert_not_called()

    async def test_read_playing_title(self):
        self.player.device_state.name = "Playing"
        self.q.update(mode="read", title="")
        await remote.run(self.q)
        remote.emit.assert_called_with(
            "movie", name="Example", phase="Playing", position=0, duration=7200
        )
        self.tv.remote_control.pause.assert_not_called()

    async def test_saved_address_discovery(self):
        tv = MagicMock()
        tv.name = "Room"
        tv.address = "192.0.2.12"
        tv.device_info.operating_system = remote.OperatingSystem.TvOS
        for multicast in ([], [tv], OSError("unavailable")):
            remote.emit.reset_mock()

            async def scan(loop, timeout):
                if isinstance(multicast, Exception):
                    raise multicast
                return multicast

            with (
                patch.object(remote.pyatv, "scan", scan),
                patch.object(
                    remote, "direct_discovery", AsyncMock(return_value=[tv])
                ) as direct,
            ):
                await remote.run({"mode": "scan", "host": tv.address})
            direct.assert_awaited_once_with(
                remote.asyncio.get_running_loop(), {tv.address}
            )
            remote.emit.assert_called_once_with(
                "found", name=tv.name, host=tv.address, identifier=None, power="unknown"
            )

    async def test_power_snapshot(self):
        atv = MagicMock()
        for value, expected in [
            (remote.PowerState.On, "awake"),
            (remote.PowerState.Off, "asleep"),
            (remote.PowerState.Unknown, "unknown"),
        ]:
            atv.power.get.return_value.power_state = value
            self.assertEqual(remote.connected_power(atv), expected)
        atv.power.get.return_value = None
        self.assertEqual(remote.connected_power(atv), "unknown")
        atv.power.turn_on.assert_not_called()

    async def test_sleep_signal(self):
        tv = MagicMock()
        tv.name = "Room"
        tv.address = "10.3.2.1"
        tv.device_info.operating_system = remote.OperatingSystem.TvOS
        tv.deep_sleep = True
        with (
            patch.object(remote.pyatv, "scan", AsyncMock(return_value=[tv])),
            patch.object(remote.pyatv, "connect", AsyncMock()) as connect,
        ):
            await remote.run({"mode": "scan", "host": ""})
            self.assertEqual(remote.emit.call_args.kwargs["power"], "asleep")
            connect.assert_not_called()

    async def test_routed_saved_devices(self):
        loop = remote.asyncio.get_running_loop()
        with (
            patch.object(
                loop,
                "getaddrinfo",
                AsyncMock(return_value=[(0, 0, 0, "", ("10.4.5.6", 0))]),
            ),
            patch.object(
                remote.mdns,
                "unicast",
                AsyncMock(return_value=remote.mdns.Response([], False, None)),
            ) as query,
            patch("pyatv.core.scan.knock.knocker", AsyncMock()) as wake,
        ):
            await remote.direct_discovery(
                loop, ["room.lan", "10.4.5.6", "192.168.91.12", "8.8.8.8", "bad/domain"]
            )
            self.assertEqual(
                sorted(call.args[1] for call in query.await_args_list),
                ["10.4.5.6", "192.168.91.12"],
            )
            wake.assert_not_called()

    async def test_replaced_tv(self):
        tv = MagicMock()
        tv.get_service.return_value.identifier = "AA:BB"
        remote.verify_device(tv, "aa:bb")
        with self.assertRaises(ValueError):
            remote.verify_device(tv, "cc:dd")

    async def test_discovery_first_use(self):
        with patch.object(remote.pyatv, "scan", AsyncMock(return_value=[])) as scan:
            await remote.run({"mode": "scan", "host": ""})
            scan.assert_awaited_once()
            remote.emit.assert_not_called()

    async def test_calibration(self):
        with patch("remote.time") as timer:
            timer.perf_counter.side_effect = [10, 10.018, 10.019, 13, 13.006]
            await remote.measure_replies(self.tv)
        self.assertEqual(self.tv.remote_control.pause.await_count, 2)
        self.tv.remote_control.play.assert_not_called()
        self.assertAlmostEqual(remote.asyncio.sleep.await_args.args[0], 2.981)
        self.assertAlmostEqual(remote.emit.call_args.kwargs["roundTrip"], 18)
        self.assertAlmostEqual(remote.emit.call_args.kwargs["followUp"], 6)
        self.assertAlmostEqual(remote.emit.call_args.kwargs["recommended"], 9)

    async def test_second_timeout(self):
        self.tv.remote_control.pause.side_effect = [None, TimeoutError()]
        with self.assertRaises(ValueError):
            await remote.measure_replies(self.tv)
        self.assertNotIn("latency", [e.args[0] for e in remote.emit.call_args_list])

    async def test_fractional_drift(self):
        now = 1800000000
        self.q.update(goal=now + 100)
        fields = dict(
            elapsedTime=397.125,
            elapsedTimeTimestamp=now - 978307200 - 3,
            playbackRate=1,
        )
        self.assertEqual(
            remote.drift_sample(self.q, fields.get, "Playing", now), (125, 3)
        )
        self.assertEqual(
            remote.drift_sample(self.q, fields.get, "Paused", now), (-2875, 3)
        )
        fields["playbackRate"] = 2
        self.assertIsNone(remote.drift_sample(self.q, fields.get, "Playing", now))
        fields["elapsedTimeTimestamp"] = None
        self.assertIsNone(remote.drift_sample(self.q, fields.get, "Paused", now))

    async def test_live_correction_keeps_playing(self):
        now = 1800000000
        self.q.update(goal=now + 60)
        self.player.device_state.name = "Playing"
        fields = dict(
            elapsedTime=439.842, elapsedTimeTimestamp=now - 978307200, playbackRate=1
        )
        self.elapsed.side_effect = fields.get
        with patch("remote.time") as timer:
            timer.time.return_value = now

            async def seek(position):
                timer.time.return_value += 0.25
                fields.update(
                    elapsedTime=position,
                    elapsedTimeTimestamp=timer.time.return_value - 978307200,
                )

            self.tv.remote_control.set_position.side_effect = seek
            await remote.correct_live(self.tv, self.q)
            self.assertEqual(
                [
                    c.args[0]
                    for c in self.tv.remote_control.set_position.await_args_list
                ],
                [438.342, 440.5],
            )
            await remote.correct_live(self.tv, self.q)
            self.assertEqual(self.tv.remote_control.set_position.await_count, 2)
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    def test_startup_delay_requires_a_new_fractional_anchor(self):
        now = 1800000000
        self.q.update(_playSent=now, _playPosition=40.25)
        fields = {"elapsedTime": 40.75, "elapsedTimeTimestamp": now - 978307200 + 0.562}
        self.assertAlmostEqual(
            remote.startup_delay(self.q, fields.get, now + 1), 0.062, places=5
        )
        self.assertIsNone(remote.startup_delay(self.q, fields.get, now + 15))
        fields["elapsedTime"] = 40.25
        self.assertIsNone(remote.startup_delay(self.q, fields.get, now + 1))

    async def test_manual_fix_uses_actual_landing_and_lead(self):
        now = 1800000000
        self.q.update(goal=now + 60, start=now - 440.142, resumeLead=0.062)
        self.player.device_state.name = "Playing"
        fields = {
            "elapsedTime": 439.86,
            "playbackRate": 0,
            "elapsedTimeTimestamp": now - 978307200,
        }
        self.elapsed.side_effect = fields.get

        async def pause():
            self.player.device_state.name = "Paused"
            fields["elapsedTimeTimestamp"] += 0.3
            fields["elapsedTime"] += 0.025

        async def seek(position):
            self.assertEqual(self.player.device_state.name, "Playing")
            fields["elapsedTime"] = position + 0.125
            fields["elapsedTimeTimestamp"] += 0.5

        self.tv.remote_control.pause.side_effect = pause
        self.tv.remote_control.set_position.side_effect = seek
        with (
            patch("remote.time.time", return_value=now),
            patch.object(remote, "wait_for_time", AsyncMock()) as wait,
        ):
            await remote.timed_fix(self.tv, self.q)
        self.tv.remote_control.set_position.assert_awaited_once_with(444)
        self.tv.remote_control.play.assert_awaited_once()
        self.assertAlmostEqual(wait.await_args.args[0], now + 4.15 - 0.062, places=5)

    async def test_rejects_a_pause_reusing_the_playing_anchor(self):
        self.player.device_state.name = "Playing"
        fields = {
            "elapsedTime": 440.125,
            "elapsedTimeTimestamp": 1234,
            "playbackRate": 0,
        }
        self.elapsed.side_effect = fields.get

        async def seek(position):
            fields.update(elapsedTime=position + 0.38, elapsedTimeTimestamp=1235)

        async def pause():
            self.player.device_state.name = "Paused"

        self.tv.remote_control.set_position.side_effect = seek
        self.tv.remote_control.pause.side_effect = pause
        self.assertIsNone(await remote.settled_pause(self.tv, self.q, 444))
        self.tv.remote_control.play.assert_not_called()

    async def test_manual_fix_holds_if_already_ahead(self):
        now = 1800000000
        self.q.update(goal=now + 60, start=now - 440.062)
        self.player.device_state.name = "Playing"
        self.elapsed.side_effect = {
            "elapsedTime": 442.1,
            "playbackRate": 0,
            "elapsedTimeTimestamp": now - 978307200,
        }.get

        async def pause():
            self.player.device_state.name = "Paused"

        self.tv.remote_control.pause.side_effect = pause
        with (
            patch("remote.time.time", return_value=now),
            patch.object(remote, "wait_for_time", AsyncMock()) as wait,
        ):
            await remote.timed_fix(self.tv, self.q)
        self.tv.remote_control.set_position.assert_not_called()
        self.tv.remote_control.play.assert_awaited_once()
        self.assertAlmostEqual(wait.await_args.args[0], now + 2.1 - 0.062, places=5)

    async def test_manual_fix_does_not_restart_a_replaced_movie(self):
        now = 1800000000
        self.q.update(goal=now + 60, start=now - 440.062)
        self.player.device_state.name = "Playing"
        self.elapsed.side_effect = {
            "elapsedTime": 442.1,
            "playbackRate": 0,
            "elapsedTimeTimestamp": now - 978307200,
        }.get

        async def pause():
            self.player.device_state.name = "Paused"

        async def change_movie(_):
            self.player.title = "A different movie"

        self.tv.remote_control.pause.side_effect = pause
        with (
            patch("remote.time.time", return_value=now),
            patch.object(remote, "wait_for_time", side_effect=change_movie),
        ):
            with self.assertRaisesRegex(ValueError, "Navigate"):
                await remote.timed_fix(self.tv, self.q)
        self.tv.remote_control.play.assert_not_called()

    async def test_monitor_accepts_one_fresh_start_from_zero_rate(self):
        now = 1800000000
        self.q.update(goal=now + 60, _playSent=now, _playPosition=440, learnStart=True)
        self.player.device_state.name = "Playing"
        self.elapsed.side_effect = {
            "elapsedTime": 440.5,
            "elapsedTimeTimestamp": now - 978307200 + 0.562,
            "playbackRate": 0,
        }.get
        with patch("remote.time") as timer:
            timer.time.return_value = now + 1

            async def step(_):
                timer.time.return_value += 10

            remote.asyncio.sleep.side_effect = step
            await remote.track_playback(self.q, self.tv)
        self.assertNotIn("_liveLead", self.q)
        self.assertAlmostEqual(self.q["_sessionStarts"][0], 62, places=3)
        starts = [
            c.kwargs["startupMS"]
            for c in remote.emit.call_args_list
            if "startupMS" in c.kwargs
        ]
        self.assertEqual(len(starts), 1)
        self.assertAlmostEqual(starts[0], 62, places=3)
        self.tv.remote_control.play.assert_not_called()
        self.tv.remote_control.set_position.assert_not_called()
        remote.connect.assert_not_called()
        self.tv.close.assert_not_called()

    async def test_restart_uses_recent_median_and_records_once(self):
        now = 1800000000
        self.q.update(
            goal=now + 60,
            _playSent=now,
            _playPosition=440,
            learnStart=True,
            _restart=True,
            recentStarts=[48, 52, 49, 51, 200, 50, 47],
        )
        self.player.device_state.name = "Playing"
        self.elapsed.side_effect = {
            "elapsedTime": 440.5,
            "elapsedTimeTimestamp": now - 978307200 + 0.562,
            "playbackRate": 0,
        }.get
        with patch("remote.time") as timer:
            timer.time.return_value = now + 1

            async def step(_):
                timer.time.return_value += 10

            remote.asyncio.sleep.side_effect = step
            await remote.track_playback(self.q, self.tv)
        self.assertAlmostEqual(self.q["_liveLead"], 0.051)
        self.assertEqual(len(self.q["_sessionStarts"]), 7)
        measurements = [
            c.kwargs["restartMS"]
            for c in remote.emit.call_args_list
            if "restartMS" in c.kwargs
        ]
        self.assertEqual(len(measurements), 1)
        self.assertAlmostEqual(measurements[0], 62, places=3)
        self.assertFalse(
            any("startupMS" in c.kwargs for c in remote.emit.call_args_list)
        )

    async def test_manual_fix_skips_paused_changed_and_late_players(self):
        now = time.time()
        self.q.update(goal=now + 60, start=now - 440)
        for phase, title, remaining in [
            ("Paused", "Example", 60),
            ("Playing", "Another", 60),
            ("Playing", "Example", 20),
        ]:
            self.player.device_state.name = phase
            self.player.title = title
            self.q["goal"] = now + remaining
            self.q["start"] = self.q["goal"] - 500
            with self.assertRaises(ValueError):
                await remote.timed_fix(self.tv, self.q)
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    async def test_live_correction_skips_paused_stale_or_late(self):
        now = 1800000000
        self.q.update(goal=now + 60)
        with patch("remote.time") as timer:
            timer.time.return_value = now
            for state, age, remaining in [
                ("Paused", 0, 60),
                ("Playing", 31, 60),
                ("Playing", 0, 24),
            ]:
                self.q["goal"] = now + remaining
                self.player.device_state.name = state
                self.elapsed.side_effect = dict(
                    elapsedTime=439.7,
                    elapsedTimeTimestamp=now - 978307200 - age,
                    playbackRate=1,
                ).get
                with self.assertRaises(ValueError):
                    await remote.correct_live(self.tv, self.q)
        self.tv.remote_control.set_position.assert_not_called()
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    async def test_paused_monitor_never_recommends_fix(self):
        now = 1800000000
        self.q.update(goal=now + 60, _correct=True)
        self.elapsed.side_effect = {
            "elapsedTime": 100,
            "elapsedTimeTimestamp": now - 978307200,
            "playbackRate": 0,
        }.get
        with patch("remote.time") as timer:
            timer.time.return_value = now

            async def tick(_):
                timer.time.return_value += 10

            remote.asyncio.sleep.side_effect = tick
            await remote.track_playback(self.q)
        events = [e.kwargs for e in remote.emit.call_args_list if e.args[0] == "drift"]
        self.assertGreater(len(events), 3)
        self.assertTrue(
            all(
                e["phase"] == "Paused" and not e["correctable"] and e["offset"] is None
                for e in events
            )
        )
        self.tv.remote_control.set_position.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    async def test_calibration_separates_verification_and_restores(self):
        await self.run_calibration(False)

    async def test_calibration_both_leads(self):
        await self.run_calibration(True)

    async def test_calibration_checks_movie_before_rewind(self):
        with self.assertRaisesRegex(ValueError, "Another movie"):
            await remote.calibrate(self.tv, {"full": True, "title": "Other"})
        self.tv.remote_control.set_position.assert_not_called()

    async def test_cancel_during_rewind_restores_without_saving(self):
        with patch.object(
            remote,
            "go_to_scene",
            AsyncMock(side_effect=[asyncio.CancelledError(), 10.125]),
        ) as seek:
            self.elapsed.side_effect = {"elapsedTime": 10.125, "playbackRate": 0}.get
            with self.assertRaises(asyncio.CancelledError):
                await remote.calibrate(self.tv, {"full": True, "title": "Example"})
            seek.assert_awaited_with(self.tv, "Example", 10.125, 7200)
            self.assertFalse(
                any(
                    call.args[0] == "calibration" for call in remote.emit.call_args_list
                )
            )

    async def run_calibration(self, full):
        now = 1800000000
        self.elapsed.side_effect = {
            "elapsedTime": 10.125,
            "elapsedTimeTimestamp": now - 978307200,
            "playbackRate": 0,
        }.get
        samples = iter([50, 55, 60, 70, 75, 80, 65, 70, 75, 100])
        with (
            patch("remote.time") as timer,
            patch.object(remote, "wait_for_time", AsyncMock()) as wait,
            patch.object(
                remote, "go_to_scene", AsyncMock(return_value=10.125)
            ) as restore,
        ):
            timer.time.return_value = now

            async def tick(n):
                timer.time.return_value += n

            async def schedule(t):
                timer.time.return_value = t

            async def seek(tv, title, target, length, **kwargs):
                self.elapsed.side_effect = {
                    "elapsedTime": target,
                    "playbackRate": 0,
                }.get
                return target

            restore.side_effect = seek

            async def play():
                start = self.elapsed("elapsedTime")
                self.player.device_state.name = "Playing"
                self.elapsed.side_effect = {
                    "elapsedTime": start + 0.5,
                    "elapsedTimeTimestamp": timer.time.return_value
                    - 978307200
                    + 0.5
                    + (150 if start == 0 else next(samples)) / 1000,
                    "playbackRate": self.tv.remote_control.play.await_count % 2,
                }.get

            async def pause():
                self.player.device_state.name = "Paused"
                self.elapsed.side_effect = {
                    "elapsedTime": 10.125,
                    "playbackRate": 0,
                }.get

            wait.side_effect = schedule
            remote.asyncio.sleep.side_effect = tick
            self.tv.remote_control.play.side_effect = play
            self.tv.remote_control.pause.side_effect = pause
            await remote.calibrate(self.tv, {"full": full, "title": "Example"})
            self.assertEqual(restore.await_count, 11 if full else 1)
            restore.assert_awaited_with(self.tv, "Example", 10.125, 7200)
        result = remote.emit.call_args.kwargs
        if full:
            self.assertEqual([round(v) for v in result["beginningSamples"]], [150] * 6)
            self.assertEqual([round(v) for v in result["beginningChecks"]], [0] * 4)
        self.assertEqual(result["recommended"], 65)
        self.assertEqual(len(result["samples"]), 6)
        self.assertEqual([round(x) for x in result["checks"]], [0, -5, -10, -35])

    async def test_calibration_requires_pause(self):
        self.player.device_state.name = "Playing"
        with self.assertRaisesRegex(ValueError, "Pause a movie"):
            await remote.calibrate(self.tv)
        self.tv.remote_control.play.assert_not_called()
        self.tv.remote_control.pause.assert_not_called()

    async def test_one_startup_fix_only_beyond_a_frame(self):
        now = 1800000000
        self.player.device_state.name = "Playing"
        for fps, first, second, expected in [
            (24, 3, 90, 0),
            (24, 41.65, 41.65, 0),
            (24, 41.7, 41.7, 1),
            (25, -40, -40, 0),
            (25, -41, -41, 1),
            (60, 17, 17, 1),
            (24, 60, 5, 0),
            (24, 65, -65, 0),
            (None, 41.7, 41.7, 0),
        ]:
            with (
                self.subTest(fps=fps, first=first, second=second),
                patch("remote.time") as timer,
                patch.object(remote, "correct_live", AsyncMock()) as fix,
            ):
                q = dict(self.q, goal=now + 60, _playSent=now, tolerance=500)
                if fps:
                    q["fps"] = fps
                timer.time.return_value = now
                fields = {
                    "elapsedTime": 440 + first / 1000,
                    "elapsedTimeTimestamp": now - 978307200,
                    "playbackRate": 1,
                }
                self.elapsed.side_effect = fields.get
                sleeps = []

                async def step(delay, sleeps=sleeps, fields=fields, second=second):
                    sleeps.append(delay)
                    fields["elapsedTime"] = 440 + second / 1000
                    timer.time.return_value += delay if len(sleeps) < 4 else 66

                remote.asyncio.sleep.side_effect = step
                remote.emit.reset_mock()
                await remote.track_playback(q)
                self.assertEqual(fix.await_count, expected)
                self.assertEqual(
                    sum(c.args[0] == "autoFix" for c in remote.emit.call_args_list),
                    expected,
                )
                if expected:
                    self.assertEqual(sleeps[0], 0.15)
                    self.assertAlmostEqual(
                        fix.await_args.args[1]["tolerance"], 1000 / fps, places=2
                    )
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    async def test_coarse_seek_aligned_to_next_second(self):
        now = 1800000000
        self.player.device_state.name = "Playing"
        self.tv.metadata.app.identifier = "service-a"
        self.q.update(goal=now + 60, cue=500.375, _coarse=True, _service="service-a")
        fields = {
            "elapsedTime": 436,
            "elapsedTimeTimestamp": now - 978307200,
            "playbackRate": 1,
        }
        self.elapsed.side_effect = fields.get
        with (
            patch("remote.time") as timer,
            patch.object(remote, "wait_for_time", AsyncMock()) as wait,
        ):
            timer.time.return_value = now

            async def advance(t):
                timer.time.return_value = t

            async def seek(x):
                fields.update(
                    elapsedTime=x,
                    elapsedTimeTimestamp=timer.time.return_value - 978307200,
                )

            wait.side_effect = advance
            self.tv.remote_control.set_position.side_effect = seek
            await remote.correct_live(self.tv, self.q)
            wait.assert_awaited_once_with(now + 0.625)
            self.tv.remote_control.set_position.assert_awaited_once_with(441)
            self.tv.remote_control.pause.assert_not_called()
            self.tv.remote_control.play.assert_not_called()

    async def test_integer_anchor_avoids_subsecond_startup_fix(self):
        now = 1800000000
        self.player.device_state.name = "Playing"
        self.q.update(goal=now + 60, cue=500.375, _playSent=now)
        self.elapsed.side_effect = {
            "elapsedTime": 440,
            "elapsedTimeTimestamp": now - 978307200,
            "playbackRate": 1,
        }.get
        with (
            patch("remote.time") as timer,
            patch.object(remote, "correct_live", AsyncMock()) as fix,
        ):
            timer.time.return_value = now

            async def step(delay):
                timer.time.return_value += (
                    1 if timer.time.return_value < now + 3 else 66
                )

            remote.asyncio.sleep.side_effect = step
            await remote.track_playback(self.q)
            fix.assert_not_awaited()
        events = [e.kwargs for e in remote.emit.call_args_list if e.args[0] == "drift"]
        self.assertTrue(
            events
            and all(
                e["coarse"] and e["offset"] == 0 and not e["correctable"]
                for e in events
            )
        )

    async def test_rounded_preview_stops_retrying(self):
        self.q.update(mode="preview", cue=12.375)
        positions = iter([600, 600] + [12] * 24)
        self.elapsed.side_effect = lambda key: (
            next(positions) if key == "elapsedTime" else 0
        )
        await remote.run(self.q)
        self.tv.remote_control.set_position.assert_awaited_once_with(12.375)
        remote.emit.assert_called_with(
            "previewed", position=12, offset=-375, coarse=True
        )

    async def test_coarse_preview_is_scoped_to_service(self):
        self.q.update(mode="preview", cue=12.375, coarse=True, service="a")
        self.tv.metadata.app.identifier = "a"
        with patch.object(remote, "go_to_scene", AsyncMock(return_value=12)) as seek:
            await remote.run(self.q)
            self.assertEqual(seek.await_args.args[2], 12)
            self.tv.metadata.app.identifier = "b"
            await remote.run(self.q)
            self.assertEqual(seek.await_args.args[2], 12.375)

    async def test_refresh_stalled_clock(self):
        manager = self.tv.metadata.get.return_value.psm
        manager.playing.location = 0
        stamp = time.time() - 978307200 - 2
        self.elapsed.side_effect = {
            "elapsedTime": 20.125,
            "elapsedTimeTimestamp": stamp,
            "playbackRate": 0,
        }.get
        msg = remote.messages.create(remote.protobuf.SET_STATE_MESSAGE)
        meta = (
            remote.protobuf.extract_inner(msg).playbackQueue.contentItems.add().metadata
        )
        meta.title = "Example"
        meta.duration = 7200
        meta.elapsedTime = 20.125
        meta.elapsedTimeTimestamp = stamp
        meta.playbackRate = 0
        manager.protocol.send_and_receive = AsyncMock(return_value=msg)
        clock = remote.PlaybackClock()
        for _ in range(2):
            self.assertEqual((await clock.fields(self.tv, self.q))("playbackRate"), 0)
        meta.elapsedTime += 1
        meta.elapsedTimeTimestamp += 1
        fresh = await clock.fields(self.tv, self.q)
        self.assertEqual(fresh("playbackRate"), 1)
        self.assertEqual(fresh("elapsedTime"), 21.125)
        meta.title = "Different"
        meta.playbackRate = 1
        self.assertEqual((await clock.fields(self.tv, self.q))("playbackRate"), 0)
        meta.title = "Example"
        self.assertEqual((await clock.fields(self.tv, self.q))("playbackRate"), 1)
        self.tv.remote_control.play.assert_not_called()
        self.tv.remote_control.set_position.assert_not_called()

    async def test_estimate_requires_explicit_request_in_monitor(self):
        now = 1800000000
        self.q.update(goal=now + 60, _correct="estimate")
        self.player.device_state.name = "Playing"
        self.elapsed.side_effect = {
            "elapsedTime": 439.86,
            "elapsedTimeTimestamp": now - 978307200,
            "playbackRate": 0,
        }.get
        with (
            patch("remote.time") as timer,
            patch.object(remote, "timed_fix", AsyncMock()) as fix,
        ):
            timer.time.return_value = now

            async def step(delay):
                timer.time.return_value += 66

            remote.asyncio.sleep.side_effect = step
            await remote.track_playback(self.q)
            fix.assert_awaited_once_with(self.tv, self.q)
            remote.emit.assert_any_call("corrected")
            self.assertNotIn("_correct", self.q)

    async def test_playing_with_zero_rate_does_not_auto_correct(self):
        now = 1800000000
        self.q.update(goal=now + 60, _playSent=now)
        self.player.device_state.name = "Playing"
        fields = {
            "elapsedTime": 440.125,
            "elapsedTimeTimestamp": now - 978307200,
            "playbackRate": 0,
        }
        self.elapsed.side_effect = fields.get
        with (
            patch("remote.time") as timer,
            patch.object(remote, "correct_live", AsyncMock()) as fix,
        ):
            timer.time.return_value = now
            moments = iter([now + 1, now + 2, now + 3, now + 4, now + 66])

            async def step(delay):
                timer.time.return_value = next(moments)
                if timer.time.return_value == now + 4:
                    fields.update(
                        playbackRate=1,
                        elapsedTime=444.005,
                        elapsedTimeTimestamp=now + 4 - 978307200,
                    )

            remote.asyncio.sleep.side_effect = step
            await remote.track_playback(self.q)
            fix.assert_not_awaited()
        events = [e.kwargs for e in remote.emit.call_args_list if e.args[0] == "drift"]
        self.assertEqual([e["offset"] for e in events], [125, 125, 125, 125, 5])
        self.assertTrue(all(e["projected"] for e in events[:-1]))
        self.assertEqual(
            [e["correctable"] for e in events], [False, False, True, True, False]
        )
        self.assertFalse(events[-1]["projected"])

    async def test_timing_recovers_after_missing_clock(self):
        now = 1800000000
        self.q.update(goal=now + 60)
        self.player.device_state.name = "Playing"
        fields = {
            "elapsedTime": 440.125,
            "elapsedTimeTimestamp": None,
            "playbackRate": 1,
        }
        self.elapsed.side_effect = fields.get
        with patch("remote.time") as timer:
            timer.time.return_value = now

            async def step(delay):
                if timer.time.return_value == now:
                    fields["elapsedTimeTimestamp"] = now - 978307200
                    timer.time.return_value += delay
                else:
                    timer.time.return_value += 66

            remote.asyncio.sleep.side_effect = step
            await remote.track_playback(self.q)
        events = [e.kwargs for e in remote.emit.call_args_list if e.args[0] == "drift"]
        self.assertEqual(remote.asyncio.sleep.await_args_list[0].args, (0.2,))
        self.assertEqual(events[0]["text"], "Waiting for the player clock…")
        self.assertEqual(events[1]["offset"], 125)
        self.assertIsNone(events[1]["text"])

    async def test_drift_threshold_and_freshness(self):
        now = 1800000000
        self.q["goal"] = now + 60
        self.player.device_state.name = "Playing"
        self.elapsed.side_effect = dict(
            elapsedTime=439.6, elapsedTimeTimestamp=now - 978307200, playbackRate=1
        ).get
        moments = iter(
            [now + 1, now + 2, now + 3, now + 4, now + 31, now + 60, now + 60.5]
        )
        with patch("remote.time") as timer:
            timer.time.return_value = now

            async def step(_):
                timer.time.return_value = next(moments)
                if timer.time.return_value == now + 3:
                    self.player.title = "Another movie"
                else:
                    self.player.title = "Example"

            remote.asyncio.sleep.side_effect = step
            await remote.track_playback(self.q)
        events = [e.kwargs for e in remote.emit.call_args_list if e.args[0] == "drift"]
        self.assertEqual(
            [e["correctable"] for e in events],
            [False, False, True, False, False, False, False],
        )
        self.assertEqual(events[2]["offset"], -400)
        self.assertIsNone(events[3]["offset"])
        self.assertTrue(events[-1]["projected"])
        remote.emit.assert_any_call("arrival", offset=-400, projected=True)
        self.tv.remote_control.pause.assert_not_called()
        self.tv.remote_control.set_position.assert_not_called()
        self.tv.remote_control.play.assert_not_called()

    async def test_no_estimate_when_tv_does_not_reply(self):
        self.tv.remote_control.pause.side_effect = TimeoutError()
        with self.assertRaises(ValueError):
            await remote.measure_replies(self.tv)
        self.assertNotIn("latency", [e.args[0] for e in remote.emit.call_args_list])
