#!/usr/bin/env python3
"""Light Sync helper: drives one or more TP-Link Tapo L530 through python-kasa.

Two ways to run it:

  * CLI test (step 1):
        TAPO_USERNAME=tuamail@mail.com python tapo_helper.py test --host 192.168.1.50 \
            --hue 280 --sat 90 --bri 60
    The password is read from TAPO_PASSWORD or asked interactively (never echoed).

  * Server mode (used by the macOS app):
        python tapo_helper.py serve
    Reads one JSON object per line on stdin, writes one JSON object per line on stdout.
    The first message must be {"cmd": "config", "bulbs": [{"id", "host", "username",
    "password"}, ...]}: every colour command then goes to all bulbs in parallel.
    Credentials travel only through the pipe: never argv, env or logs.

Power notes: the process sleeps on stdin (no polling, no timers while idle), keeps one
device session open, coalesces bursts of commands and never sends more than one colour
change every MIN_INTERVAL seconds (newer colours replace queued ones).
"""
from __future__ import annotations

import argparse
import asyncio
import getpass
import json
import math
import os
import sys
import time
from typing import Optional

try:
    from kasa import AuthenticationError, Credentials, Discover, KasaException, Module
    from kasa.exceptions import UnsupportedDeviceError
except ImportError:  # pragma: no cover - reported to the app as a clear error
    print(json.dumps({"event": "fatal", "kind": "missing_dependency",
                      "message": "python-kasa non installato nel venv"}), flush=True)
    sys.exit(3)

MIN_INTERVAL = 0.25     # minimum seconds between two colour commands (bursts are coalesced)
FADE_TIME = 1.0         # default duration of the software fade (Tapo ignores `transition`)
FADE_RATE = 5.0         # default fade steps per second ("smoothness")
MAX_FADE_RATE = 12.0
CONNECT_TIMEOUT = 6
OFF_FADE_MIN = 1.5      # seconds: fading out on pause / back in on play is never shorter
RETRY_AFTER = 30        # seconds before retrying a bulb that did not answer
BREATHE_PERIOD = 12.0   # default seconds for one full "breathing" cycle (app: 3-30 s)
BREATHE_STEPS = 8       # bulb commands per cycle (sparse: lets Wi-Fi idle)
BREATHE_DEPTH = 0.55    # brightness dips to 45% of the base value
CYCLE_HOLD = 12.0       # default seconds each palette colour is held in "cycle" mode (app: 2-60 s)
FLASH_TIME = 0.35       # seconds of the bright pulse when the track changes
FLASH_LEVEL = 1.0       # default pulse intensity: 1 = full brightness, 0.1 = barely brighter


def log(msg: str) -> None:
    """Diagnostics go to stderr only, and never contain credentials."""
    print(f"[tapo_helper] {msg}", file=sys.stderr, flush=True)


def clamp(v: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, v))


def classify(exc: BaseException) -> str:
    if isinstance(exc, AuthenticationError):
        return "auth"
    if isinstance(exc, UnsupportedDeviceError):
        return "unsupported"
    if isinstance(exc, (asyncio.TimeoutError, OSError, ConnectionError)):
        return "unreachable"
    name = type(exc).__name__.lower()
    if "timeout" in name or "connection" in name:
        return "unreachable"
    return "device"


class Bulb:
    """One long-lived session to the bulb, re-created once on session errors."""

    def __init__(self, host: str, username: str, password: str) -> None:
        self.host = host
        self._creds = Credentials(username, password)
        self._dev = None
        self.state: Optional[tuple] = None   # last (h, s, v) or ("white", temp, v) applied
        self.is_on: Optional[bool] = None

    async def connect(self) -> None:
        try:
            await self._connect()
        except (asyncio.TimeoutError, KasaException, OSError) as exc:
            if isinstance(exc, AuthenticationError):
                raise
            # Discovery only says "timed out". A direct TCP attempt tells "bulb off"
            # apart from Errno 65, which on macOS means Local Network access is denied.
            if await self._host_unreachable():
                raise OSError(65, "No route to host: accesso alla rete locale negato da macOS") from exc
            raise

    async def _host_unreachable(self) -> bool:
        try:
            _, writer = await asyncio.wait_for(asyncio.open_connection(self.host, 80), timeout=2)
            writer.close()
            return False
        except OSError as e:
            return e.errno == 65
        except Exception:  # noqa: BLE001
            return False

    async def _connect(self) -> None:
        await self.close()
        dev = await asyncio.wait_for(
            Discover.discover_single(self.host, credentials=self._creds,
                                     discovery_timeout=CONNECT_TIMEOUT, timeout=CONNECT_TIMEOUT),
            timeout=CONNECT_TIMEOUT * 2,
        )
        if dev is None:
            raise ConnectionError("lampadina non trovata")
        try:
            await dev.update()
        except BaseException:
            try:
                await dev.disconnect()   # do not leak the HTTP session on failed logins
            except Exception:  # noqa: BLE001
                pass
            raise
        if Module.Light not in dev.modules:
            raise KasaException(f"{dev.model} non è una lampadina a colori")
        self._dev = dev
        self.is_on = dev.is_on
        log(f"connected to {dev.model} ({self.host})")

    @property
    def connected(self) -> bool:
        return self._dev is not None

    async def close(self) -> None:
        if self._dev is not None:
            try:
                await self._dev.disconnect()
            except Exception:  # noqa: BLE001 - closing is best effort
                pass
        self._dev = None

    async def _run(self, op):
        """Run op(dev); on failure reconnect once and retry (expired KLAP session, etc.)."""
        if self._dev is None:
            await self.connect()
        try:
            return await op(self._dev)
        except AuthenticationError:
            raise
        except Exception as exc:  # noqa: BLE001
            log(f"session error ({type(exc).__name__}), reconnecting once")
            await self.connect()
            return await op(self._dev)

    async def ensure_on(self) -> None:
        if self.is_on is not True:
            await self._run(lambda d: d.turn_on())
            self.is_on = True

    async def set_hsv(self, h: int, s: int, v: int) -> None:
        await self.ensure_on()
        await self._run(lambda d: d.modules[Module.Light].set_hsv(h, s, v))
        self.state = (h, s, v)

    async def set_white(self, temp: int, v: int) -> None:
        await self.ensure_on()

        async def op(d):
            light = d.modules[Module.Light]
            rng = light.get_feature("color_temp")
            t = int(clamp(temp, rng.minimum_value, rng.maximum_value))
            await light.set_color_temp(t, brightness=v)

        await self._run(op)
        self.state = ("white", temp, v)

    async def turn_off(self) -> None:
        await self._run(lambda d: d.turn_off())
        self.is_on = False


def fade_path(start: Optional[tuple], end: tuple, steps: int):
    """HSV points from start to end, hue along the shortest arc. Last point == end."""
    if not start or start[0] == "white" or steps <= 1:
        return [end]
    h0, s0, v0 = start
    h1, s1, v1 = end
    dh = ((h1 - h0 + 540) % 360) - 180
    if abs(dh) < 4 and abs(s1 - s0) < 4 and abs(v1 - v0) < 4:
        return [end]
    pts = []
    for i in range(1, steps + 1):
        t = i / steps
        t = t * t * (3 - 2 * t)          # ease in/out: softer start and end
        pts.append((int(round(h0 + dh * t)) % 360,
                    int(round(s0 + (s1 - s0) * t)),
                    int(round(v0 + (v1 - v0) * t))))
    return pts


def num(msg: dict, key: str, default: float, lo: float, hi: float) -> float:
    """A numeric option from the app, clamped; falls back to the default if invalid."""
    try:
        return clamp(float(msg.get(key, default)), lo, hi)
    except (TypeError, ValueError):
        return default


def fade_params(msg: dict) -> tuple:
    """(duration s, steps/s) requested by the app, clamped to safe values."""
    try:
        duration = clamp(float(msg.get("fade_time", FADE_TIME)), 0, 10)
        rate = clamp(float(msg.get("fade_rate", FADE_RATE)), 1, MAX_FADE_RATE)
    except (TypeError, ValueError):
        duration, rate = FADE_TIME, FADE_RATE
    return duration, rate


class Server:
    """Drives one or more bulbs. Every colour command goes to all of them in parallel;
    a bulb that does not answer is skipped for RETRY_AFTER seconds so it never slows
    the others down."""

    def __init__(self) -> None:
        self.bulbs: dict = {}                  # id -> Bulb, in the app's order
        self.retry_at: dict = {}               # id -> monotonic time of the next connect attempt
        self.retry_tasks: dict = {}            # id -> background reconnect task
        self.target: Optional[dict] = None
        self.wake = asyncio.Event()
        self.last_applied = 0.0
        self.effect_task: Optional[asyncio.Task] = None
        self.effect_stop = asyncio.Event()

    @property
    def bulb(self) -> Optional[Bulb]:
        """First bulb (single-bulb CLI test)."""
        return next(iter(self.bulbs.values()), None)

    @bulb.setter
    def bulb(self, value: Bulb) -> None:
        self.bulbs = {"main": value}

    def emit(self, **payload) -> None:
        if payload.get("event") in ("ready", "error"):
            # Events carry device error codes and bulb ids only, never credentials.
            log(f"{payload.get('event')} bulb={payload.get('bulb')} {payload.get('kind', '')} {payload.get('message', '')}".rstrip())
        sys.stdout.write(json.dumps(payload) + "\n")
        sys.stdout.flush()

    async def reader(self) -> None:
        loop = asyncio.get_running_loop()
        reader = asyncio.StreamReader()
        await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
        while True:
            line = await reader.readline()
            if not line:  # app closed the pipe -> exit quietly
                break
            try:
                msg = json.loads(line)
            except json.JSONDecodeError:
                self.emit(event="error", kind="protocol", message="JSON non valido")
                continue
            await self.handle(msg)

    async def handle(self, msg: dict) -> None:
        cmd = msg.get("cmd")
        if cmd == "config":
            await self.configure(msg)
        elif cmd in ("hsv", "white", "off"):
            self.effect_stop.set()     # any running effect ends at its next step
            self.target = msg          # latest wins: intermediate commands are dropped
            self.wake.set()
        elif cmd == "ping":
            self.emit(event="pong")
        else:
            self.emit(event="error", kind="protocol", message=f"comando sconosciuto: {cmd}")

    async def configure(self, msg: dict) -> None:
        """{"cmd":"config","bulbs":[{"id","host","username","password"}, ...]}
        (the old single-bulb form with host/username/password is accepted too)."""
        await self.stop_effect()
        for t in self.retry_tasks.values():
            t.cancel()
        self.retry_tasks = {}
        for b in self.bulbs.values():
            await b.close()
        entries = msg.get("bulbs")
        if entries is None:
            entries = [{"id": "main", "host": msg.get("host", ""),
                        "username": msg.get("username", ""), "password": msg.get("password", "")}]
        self.bulbs = {str(e.get("id")): Bulb(str(e.get("host", "")), str(e.get("username", "")),
                                             str(e.get("password", "")))
                      for e in entries if e.get("host")}
        self.retry_at = {}
        log(f"config: {len(self.bulbs)} bulb(s) " + ", ".join(b.host for b in self.bulbs.values()))
        if not self.bulbs:
            self.emit(event="error", kind="protocol", message="nessuna lampadina configurata")
            return
        await asyncio.gather(*(self.connect_one(i, b) for i, b in self.bulbs.items()))

    async def connect_one(self, bulb_id: str, bulb: Bulb) -> bool:
        try:
            await bulb.connect()
            self.retry_at.pop(bulb_id, None)
            self.emit(event="ready", bulb=bulb_id)
            return True
        except Exception as exc:  # noqa: BLE001
            self.retry_at[bulb_id] = time.monotonic() + RETRY_AFTER
            self.emit(event="error", bulb=bulb_id, kind=classify(exc), message=str(exc) or type(exc).__name__)
            self.schedule_retry(bulb_id, bulb)
            return False

    def schedule_retry(self, bulb_id: str, bulb: Bulb) -> None:
        """Keeps trying a bulb that did not answer (switched off at the wall, macOS still
        asking for Local Network access…) every RETRY_AFTER s, so it comes back by itself
        instead of waiting for the next song. "ready" makes the app re-send the colour."""
        task = self.retry_tasks.get(bulb_id)
        if task is not None and not task.done():
            return

        async def retry() -> None:
            await asyncio.sleep(RETRY_AFTER)
            if self.bulbs.get(bulb_id) is bulb and not bulb.connected:
                self.retry_tasks.pop(bulb_id, None)
                await self.connect_one(bulb_id, bulb)

        self.retry_tasks[bulb_id] = asyncio.create_task(retry())

    async def usable(self, bulb_id: str, bulb: Bulb) -> bool:
        """Connected, or due for a new connection attempt."""
        if bulb.connected:
            return True
        if time.monotonic() < self.retry_at.get(bulb_id, 0):
            return False
        return await self.connect_one(bulb_id, bulb)

    async def worker(self) -> None:
        while True:
            await self.wake.wait()
            wait = self.last_applied + MIN_INTERVAL - time.monotonic()
            if wait > 0:
                await asyncio.sleep(wait)      # rate limit; newer targets replace older ones
            self.wake.clear()
            msg, self.target = self.target, None
            if msg is None:
                continue
            if not self.bulbs:
                self.emit(event="error", kind="protocol", message="config mancante")
                continue
            await self.stop_effect()           # never two writers on a bulb session
            ok = await asyncio.gather(*(self.apply_one(i, b, idx, msg)
                                        for idx, (i, b) in enumerate(self.bulbs.items())))
            if any(ok):
                self.start_effect(msg)
                self.emit(event="applied", cmd=msg["cmd"])
            self.last_applied = time.monotonic()

    async def apply_one(self, bulb_id: str, bulb: Bulb, index: int, msg: dict) -> bool:
        if not await self.usable(bulb_id, bulb):
            return False
        try:
            await self.apply(msg, bulb, index)
            return True
        except Exception as exc:  # noqa: BLE001
            await bulb.close()                 # reconnect on the next command
            self.retry_at[bulb_id] = time.monotonic() + RETRY_AFTER
            self.emit(event="error", bulb=bulb_id, kind=classify(exc), message=str(exc) or type(exc).__name__)
            self.schedule_retry(bulb_id, bulb)
            return False

    @staticmethod
    def color_for(msg: dict, index: int) -> tuple:
        """This bulb's colour: with "spread", bulbs take successive palette colours."""
        palette = [c for c in msg.get("palette") or [] if len(c) == 3]
        if msg.get("spread") and palette:
            h, s, v = palette[index % len(palette)]
        else:
            h, s, v = msg.get("h", 0), msg.get("s", 100), msg.get("v", 50)
        return int(h) % 360, int(clamp(s, 0, 100)), int(clamp(v, 1, 100))

    async def apply(self, msg: dict, bulb: Optional[Bulb] = None, index: int = 0) -> None:
        bulb = bulb or self.bulb
        cmd = msg["cmd"]
        duration, rate = fade_params(msg)
        fading = msg.get("fade", True) and duration > 0
        if cmd == "off":
            # Dim down to 1 % first, then switch off: no hard cut when the music stops.
            st = bulb.state
            if fading and bulb.is_on and st and st[0] != "white" and st[2] > 1:
                done = await self.fade_to(bulb, (st[0], st[1], 1), max(OFF_FADE_MIN, duration), rate,
                                          stop=lambda: self.target is not None)
                if not done:
                    return             # music came back mid-fade: the new colour takes over
            await bulb.turn_off()
            return
        v = int(clamp(msg.get("v", 50), 1, 100))
        if cmd == "white":
            await bulb.set_white(int(msg.get("temp", 2700)), v)
            return
        end = self.color_for(msg, index)
        v = end[2]
        was_on = bulb.is_on
        if not was_on and fading:
            # Coming back from off: start from 1 % (the bulb remembers the faded-out level)
            # and rise to the new colour instead of popping on at full brightness.
            st = bulb.state
            bulb.state = (st[0], st[1], 1) if st and st[0] != "white" else (end[0], end[1], 1)
        if msg.get("flash") and was_on:
            level = num(msg, "flash_level", FLASH_LEVEL, 0, 1)
            peak = int(round(v + (100 - v) * level))
            await bulb.set_hsv(end[0], end[1], max(peak, min(100, v + 5)))   # short pulse
            await asyncio.sleep(FLASH_TIME)
        if not fading:
            duration = 0
        elif not was_on:
            duration = max(OFF_FADE_MIN, duration)
        await self.fade_to(bulb, end, duration, rate, stop=lambda: self.target is not None)

    async def fade_to(self, bulb: Bulb, end: tuple, duration: float, rate: float, stop) -> bool:
        """Software fade lasting `duration` s with about `rate` steps per second.

        Points are scheduled on a clock: if the bulb answers slowly, late points are
        skipped so the fade still ends on time. `stop()` -> True aborts (returns False).
        """
        steps = max(1, int(round(duration * rate)))
        pts = fade_path(bulb.state, end, steps)
        dt = duration / len(pts) if duration > 0 else 0
        t0 = time.monotonic()
        k = 0
        while True:
            await bulb.set_hsv(*pts[k])
            if k == len(pts) - 1:
                return True
            nxt = min(len(pts) - 1, max(k + 1, int((time.monotonic() - t0) / dt) if dt else k + 1))
            delay = t0 + nxt * dt - time.monotonic()
            if delay > 0:
                await asyncio.sleep(delay)
            if stop():
                return False               # a newer colour arrived / effect stopped
            k = nxt

    # -- Optional effects. They run here, next to the bulbs, so the Mac app stays asleep. --

    def start_effect(self, msg: dict) -> None:
        effect = msg.get("effect") or "none"
        if msg.get("cmd") != "hsv" or effect == "none":
            return
        self.effect_stop.clear()
        self.effect_task = asyncio.create_task(self.run_effects(effect, msg))

    async def stop_effect(self) -> None:
        if self.effect_task is not None:
            self.effect_stop.set()
            try:
                await self.effect_task
            except Exception:  # noqa: BLE001
                pass
            self.effect_task = None

    async def pause(self, seconds: float) -> bool:
        """Sleep, waking early if the effect is stopped. True = keep going."""
        try:
            await asyncio.wait_for(self.effect_stop.wait(), timeout=seconds)
            return False
        except asyncio.TimeoutError:
            return True

    async def run_effects(self, effect: str, msg: dict) -> None:
        await asyncio.gather(*(self.run_effect(effect, msg, i, b, idx)
                               for idx, (i, b) in enumerate(self.bulbs.items()) if b.connected))

    async def run_effect(self, effect: str, msg: dict, bulb_id: str = "main",
                         bulb: Optional[Bulb] = None, index: int = 0) -> None:
        bulb = bulb or self.bulb
        h, s, v = self.color_for(msg, index)
        try:
            if effect == "breathe":
                step = num(msg, "breathe_period", BREATHE_PERIOD, 3, 30) / BREATHE_STEPS
                i = 0
                while await self.pause(step):
                    i += 1
                    phase = (1 - math.cos(2 * math.pi * i / BREATHE_STEPS)) / 2   # 0 -> 1 -> 0
                    level = max(1, int(round(v * (1 - BREATHE_DEPTH * phase))))
                    await bulb.set_hsv(h, s, level)
            elif effect == "cycle":
                palette = [tuple(int(x) for x in c) for c in msg.get("palette") or [] if len(c) == 3]
                if len(palette) < 2:
                    return
                i = index % len(palette) if msg.get("spread") else 0
                hold = num(msg, "cycle_hold", CYCLE_HOLD, 2, 60)
                duration, rate = fade_params(msg)
                duration = min(max(1.5, duration * 2), hold * 0.75)   # the fade fits inside the hold
                while await self.pause(hold):
                    i = (i + 1) % len(palette)
                    if not await self.fade_to(bulb, palette[i], duration, rate,
                                              stop=self.effect_stop.is_set):
                        return
        except Exception as exc:  # noqa: BLE001
            self.emit(event="error", bulb=bulb_id, kind=classify(exc), message=str(exc) or type(exc).__name__)

    async def run(self) -> None:
        work = asyncio.create_task(self.worker())
        try:
            await self.reader()
        finally:
            self.effect_stop.set()
            work.cancel()
            for t in self.retry_tasks.values():
                t.cancel()
            for b in self.bulbs.values():
                await b.close()


async def discover(timeout: float) -> int:
    """Lists the Tapo/Kasa devices on the local network as one JSON line.

    No credentials are needed or sent. For TPAP bulbs "owner" is the md5 the bulb
    announces for its account, so the app can tell which ones belong to the user.
    """
    found = []
    try:
        devices = await Discover.discover(discovery_timeout=timeout)
    except Exception as exc:  # noqa: BLE001
        print(json.dumps({"error": str(exc) or type(exc).__name__}), flush=True)
        return 1
    for host, dev in devices.items():
        conn = getattr(getattr(dev, "config", None), "connection_type", None)
        owner = getattr(getattr(conn, "tpap", None), "owner", None)
        model = getattr(dev, "model", None) or "?"
        found.append({"host": str(host), "model": str(model), "owner": owner.lower() if owner else None})
        try:
            await dev.disconnect()
        except Exception:  # noqa: BLE001
            pass
    found.sort(key=lambda d: tuple(int(x) if x.isdigit() else 0 for x in d["host"].split(".")))
    print(json.dumps({"devices": found}), flush=True)
    return 0


async def cli_test(args) -> int:
    username = os.environ.get("TAPO_USERNAME") or input("Email account Tapo: ")
    password = os.environ.get("TAPO_PASSWORD") or getpass.getpass("Password Tapo: ")
    bulb = Bulb(args.host, username, password)
    try:
        await bulb.connect()
        if args.off:
            await bulb.turn_off()
            print("OK: lampadina spenta")
        elif args.white:
            await bulb.set_white(2700, args.bri)
            print(f"OK: bianco caldo 2700K, luminosità {args.bri}")
        elif args.effect != "none":
            server = Server()
            server.bulb = bulb
            h2 = (args.hue + 120) % 360
            msg = {"cmd": "hsv", "h": args.hue % 360, "s": args.sat, "v": args.bri, "fade": True,
                   "fade_time": args.fade_time, "fade_rate": args.fade_rate,
                   "effect": args.effect, "flash": True, "flash_level": args.flash_level,
                   "breathe_period": args.breathe_period, "cycle_hold": args.cycle_hold,
                   "palette": [[args.hue % 360, args.sat, args.bri], [h2, args.sat, args.bri]]}
            await server.apply(msg, bulb)
            server.start_effect(msg)
            print(f"OK: effetto {args.effect} per {args.seconds} s (Ctrl+C per fermare)")
            await asyncio.sleep(args.seconds)
            await server.stop_effect()
        else:
            await bulb.set_hsv(args.hue % 360, args.sat, args.bri)
            print(f"OK: hue={args.hue} sat={args.sat} bri={args.bri}")
        return 0
    except AuthenticationError as exc:
        if "another TP-Link account" in str(exc):
            print("ERRORE: questa lampadina appartiene a un altro account Tapo "
                  "(l'email non corrisponde; la password non è stata inviata)", file=sys.stderr)
        else:
            # python-kasa messages carry device error codes, never the password.
            print(f"ERRORE: credenziali Tapo rifiutate ({exc})", file=sys.stderr)
        return 2
    except Exception as exc:  # noqa: BLE001
        print(f"ERRORE ({classify(exc)}): {exc or type(exc).__name__}", file=sys.stderr)
        return 1
    finally:
        await bulb.close()


def main() -> int:
    p = argparse.ArgumentParser(description="Light Sync helper per Tapo L530")
    sub = p.add_subparsers(dest="mode", required=True)
    sub.add_parser("serve", help="modalità JSON-lines usata dall'app")
    d = sub.add_parser("discover", help="elenca le lampadine in rete (JSON)")
    d.add_argument("--timeout", type=float, default=4)
    t = sub.add_parser("test", help="imposta un colore fisso e termina")
    t.add_argument("--host", required=True, help="IP della lampadina")
    t.add_argument("--hue", type=int, default=0, help="0-360")
    t.add_argument("--sat", type=int, default=100, help="0-100")
    t.add_argument("--bri", type=int, default=60, help="1-100")
    t.add_argument("--white", action="store_true", help="bianco caldo invece del colore")
    t.add_argument("--off", action="store_true", help="spegni la lampadina")
    t.add_argument("--effect", choices=["none", "breathe", "cycle"], default="none",
                   help="prova un effetto (cycle alterna il colore con quello a +120°)")
    t.add_argument("--seconds", type=int, default=30, help="durata della prova effetto")
    t.add_argument("--fade-time", type=float, default=FADE_TIME, help="durata dissolvenza (s)")
    t.add_argument("--fade-rate", type=float, default=FADE_RATE, help="passi al secondo")
    t.add_argument("--flash-level", type=float, default=FLASH_LEVEL, help="intensità lampo 0-1")
    t.add_argument("--breathe-period", type=float, default=BREATHE_PERIOD, help="secondi per respiro")
    t.add_argument("--cycle-hold", type=float, default=CYCLE_HOLD, help="secondi per colore")
    t.add_argument("--debug", action="store_true", help="log dettagliato di python-kasa su stderr")
    args = p.parse_args()
    if args.mode == "discover":
        return asyncio.run(discover(args.timeout))
    if args.mode == "test":
        if args.debug:
            import logging
            logging.basicConfig(level=logging.DEBUG, format="%(name)s: %(message)s")
        return asyncio.run(cli_test(args))
    try:
        asyncio.run(Server().run())
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
