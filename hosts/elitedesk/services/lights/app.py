"""Tiny LAN web app to control Matter lights via the local matterjs-server."""
import asyncio
import colorsys
import json
import logging
import os
import uuid
from pathlib import Path

import aiohttp
from aiohttp import web
from chip.clusters import Objects as clusters
from matter_server.client import MatterClient

MATTER_URL = os.environ.get("MATTER_URL", "ws://127.0.0.1:5580/ws")
HOST = os.environ.get("HOST", "0.0.0.0")
PORT = int(os.environ.get("PORT", "8080"))
# Optional friendly names, e.g. NAMES="9=Living room,10=Bedroom"
NAMES = dict(p.split("=", 1) for p in os.environ.get("NAMES", "").split(",") if "=" in p)

EP = 1                                          # light endpoint
T = 4                                           # transition, 1/10 s
OPTS = dict(optionsMask=1, optionsOverride=1)   # ExecuteIfOff
OO, LC, CC = clusters.OnOff, clusters.LevelControl, clusters.ColorControl
HERE = Path(__file__).parent
# systemd's StateDirectory= sets STATE_DIRECTORY; fall back to ./data when run by hand
STATE_DIR = Path(os.environ.get("STATE_DIRECTORY", HERE / "data"))
log = logging.getLogger("lights")


# ---------- colour helpers ----------
def _lin(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _gam(c):
    return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


def hex_to_xy(h):
    h = h.lstrip("#")
    r, g, b = (_lin(int(h[i:i + 2], 16) / 255) for i in (0, 2, 4))
    X = 0.4124 * r + 0.3576 * g + 0.1805 * b
    Y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    Z = 0.0193 * r + 0.1192 * g + 0.9505 * b
    s = X + Y + Z or 1
    return tuple(min(65279, round(v / s * 65536)) for v in (X, Y))


def hex_to_hs(h):
    """sRGB hex -> (hue 0..1, saturation 0..1), ignoring lightness."""
    h = h.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))
    hue, sat, _ = colorsys.rgb_to_hsv(r, g, b)
    return hue, sat


def hs_to_hex(hue, sat):
    r, g, b = colorsys.hsv_to_rgb(hue, sat, 1.0)
    return "#" + "".join(f"{round(c * 255):02x}" for c in (r, g, b))


def xy_to_hex(mx, my):
    x, y = mx / 65536, my / 65536
    if y <= 0:
        return None
    X, Y, Z = x / y, 1.0, (1 - x - y) / y
    rgb = [3.2406 * X - 1.5372 * Y - 0.4986 * Z,
           -0.9689 * X + 1.8758 * Y + 0.0415 * Z,
           0.0557 * X - 0.2040 * Y + 1.0570 * Z]
    rgb = [max(0.0, c) for c in rgb]
    m = max(rgb) or 1
    return "#" + "".join(f"{round(_gam(c / m) * 255):02x}" for c in rgb)


# ---------- Matter connection (auto-reconnect) ----------
class Matter:
    def __init__(self):
        self.client = None

    async def run(self, session):
        while True:
            try:
                client = MatterClient(MATTER_URL, session)
                await client.connect()
                ready = asyncio.Event()
                listener = asyncio.create_task(client.start_listening(ready))
                await ready.wait()
                self.client = client
                log.info("connected to %s", MATTER_URL)
                await listener                      # returns/raises when the connection drops
            except asyncio.CancelledError:
                raise
            except Exception as err:                # noqa: BLE001
                log.warning("matter connection: %s", err)
            self.client = None
            await asyncio.sleep(5)


matter = Matter()


def light_state(node):
    def g(cluster, attr, ep=EP):
        try:
            return node.get_attribute_value(ep, cluster, attr)
        except Exception:                           # noqa: BLE001
            return None

    on = g(OO, OO.Attributes.OnOff)
    if on is None:                                  # not a light
        return None
    caps = g(CC, CC.Attributes.ColorCapabilities) or 0
    ct_min = g(CC, CC.Attributes.ColorTempPhysicalMinMireds)
    ct_max = g(CC, CC.Attributes.ColorTempPhysicalMaxMireds)
    mireds = g(CC, CC.Attributes.ColorTemperatureMireds)
    mode = g(CC, CC.Attributes.ColorMode)           # 0 = hue/sat, 1 = xy, 2 = colour temperature
    level = g(LC, LC.Attributes.CurrentLevel)
    hexval = None
    if mode == 0:
        sat = g(CC, CC.Attributes.CurrentSaturation)
        ehue = g(CC, CC.Attributes.EnhancedCurrentHue)
        hue = ehue / 65536 if ehue is not None else (g(CC, CC.Attributes.CurrentHue) or 0) / 254
        if sat is not None:
            hexval = hs_to_hex(hue, sat / 254)
    elif mode == 1:
        x, y = g(CC, CC.Attributes.CurrentX), g(CC, CC.Attributes.CurrentY)
        if x is not None and y is not None:
            hexval = xy_to_hex(x, y)
    label = g(clusters.BasicInformation, clusters.BasicInformation.Attributes.NodeLabel, ep=0)
    return {
        "id": node.node_id,
        "name": NAMES.get(str(node.node_id)) or label or f"Light {node.node_id}",
        "available": node.available,
        "on": bool(on),
        "level": round((level or 0) / 254 * 100),
        "color": bool(caps & 0b1001),               # hue/sat or xy supported
        "temp": bool(caps >> 4 & 1),                # colour temperature supported
        "mode": mode,
        "hex": hexval,
        "kelvin": round(1e6 / mireds) if mireds else None,
        "kelvin_min": round(1e6 / ct_max) if ct_max else 2200,
        "kelvin_max": round(1e6 / ct_min) if ct_min else 4000,
    }


def colour_command(node_id, hexval):
    """Prefer hue/saturation: the bulb then maps the colour into what its own LEDs
    can produce, instead of clipping an sRGB xy point it cannot reach."""
    caps = 0
    try:
        caps = matter.client.get_node(node_id).get_attribute_value(
            EP, CC, CC.Attributes.ColorCapabilities) or 0
    except Exception:                               # noqa: BLE001
        pass
    hue, sat = hex_to_hs(hexval)
    s = round(sat * 254)
    if caps & 0b10:                                 # enhanced hue (16-bit)
        return CC.Commands.EnhancedMoveToHueAndSaturation(
            enhancedHue=round(hue * 65535), saturation=s, transitionTime=T, **OPTS)
    if caps & 0b1:                                  # standard hue/saturation
        return CC.Commands.MoveToHueAndSaturation(
            hue=min(254, round(hue * 254)), saturation=s, transitionTime=T, **OPTS)
    x, y = hex_to_xy(hexval)                        # xy-only bulbs
    return CC.Commands.MoveToColor(colorX=x, colorY=y, transitionTime=T, **OPTS)


# ---------- presets (a JSON file) ----------
class Presets:
    """Presets stored in one small JSON file, written atomically."""

    def __init__(self, path: Path):
        self.path = path
        self.lock = asyncio.Lock()

    def load(self) -> list:
        try:
            return json.loads(self.path.read_text()).get("presets", [])
        except FileNotFoundError:
            return []
        except (OSError, ValueError) as err:
            log.warning("could not read %s: %s", self.path, err)
            return []

    def _save(self, presets: list):
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps({"presets": presets}, indent=2, ensure_ascii=False))
        os.replace(tmp, self.path)                  # atomic: never a half-written file

    async def upsert(self, name: str, lights: dict) -> dict:
        async with self.lock:
            presets = self.load()
            existing = next((p for p in presets if p["name"].lower() == name.lower()), None)
            if existing:                            # same name overwrites
                existing["lights"] = lights
                preset = existing
            else:
                preset = {"id": uuid.uuid4().hex[:8], "name": name, "lights": lights}
                presets.append(preset)
            self._save(presets)
            return preset

    async def delete(self, preset_id: str) -> bool:
        async with self.lock:
            presets = self.load()
            kept = [p for p in presets if p["id"] != preset_id]
            if len(kept) == len(presets):
                return False
            self._save(kept)
            return True


presets = Presets(STATE_DIR / "presets.json")


def capture(node) -> dict | None:
    """Snapshot one light in the bulb's own units, so recall is exact."""
    def g(cluster, attr):
        try:
            return node.get_attribute_value(EP, cluster, attr)
        except Exception:                           # noqa: BLE001
            return None

    on = g(OO, OO.Attributes.OnOff)
    if on is None or not node.available:
        return None
    snap = {"on": bool(on), "level": g(LC, LC.Attributes.CurrentLevel)}
    mode = g(CC, CC.Attributes.ColorMode)
    if mode == 2:
        snap["mireds"] = g(CC, CC.Attributes.ColorTemperatureMireds)
    elif mode == 0:
        snap["sat"] = g(CC, CC.Attributes.CurrentSaturation)
        ehue = g(CC, CC.Attributes.EnhancedCurrentHue)
        if ehue is not None:
            snap["ehue"] = ehue
        else:
            snap["hue"] = g(CC, CC.Attributes.CurrentHue)
    elif mode == 1:
        snap["x"], snap["y"] = g(CC, CC.Attributes.CurrentX), g(CC, CC.Attributes.CurrentY)
    return snap


async def recall(node_id: int, snap: dict):
    send = matter.client.send_device_command
    if not snap.get("on"):
        await send(node_id, EP, OO.Commands.Off())
        return
    # colour first (allowed while off), then level, which also switches the light on
    if snap.get("mireds"):
        await send(node_id, EP, CC.Commands.MoveToColorTemperature(
            colorTemperatureMireds=snap["mireds"], transitionTime=T, **OPTS))
    elif snap.get("ehue") is not None and snap.get("sat") is not None:
        await send(node_id, EP, CC.Commands.EnhancedMoveToHueAndSaturation(
            enhancedHue=snap["ehue"], saturation=snap["sat"], transitionTime=T, **OPTS))
    elif snap.get("hue") is not None and snap.get("sat") is not None:
        await send(node_id, EP, CC.Commands.MoveToHueAndSaturation(
            hue=snap["hue"], saturation=snap["sat"], transitionTime=T, **OPTS))
    elif snap.get("x") is not None and snap.get("y") is not None:
        await send(node_id, EP, CC.Commands.MoveToColor(
            colorX=snap["x"], colorY=snap["y"], transitionTime=T, **OPTS))
    if snap.get("level"):
        await send(node_id, EP, LC.Commands.MoveToLevelWithOnOff(
            level=max(1, snap["level"]), transitionTime=T, optionsMask=0, optionsOverride=0))
    else:
        await send(node_id, EP, OO.Commands.On())


# ---------- HTTP ----------
async def index(_):
    return web.FileResponse(HERE / "index.html")


async def state(_):
    if not matter.client:
        return web.json_response({"error": "matter server not connected"}, status=503)
    lights = [s for n in matter.client.get_nodes() if (s := light_state(n))]
    return web.json_response({"lights": sorted(lights, key=lambda l: l["id"])})


async def command(request):
    if not matter.client:
        return web.json_response({"error": "matter server not connected"}, status=503)
    node = int(request.match_info["id"])
    body = await request.json()
    send = matter.client.send_device_command
    try:
        if "on" in body:
            await send(node, EP, OO.Commands.On() if body["on"] else OO.Commands.Off())
        if "level" in body:
            lvl = max(1, min(254, round(int(body["level"]) / 100 * 254)))
            await send(node, EP, LC.Commands.MoveToLevelWithOnOff(
                level=lvl, transitionTime=T, optionsMask=0, optionsOverride=0))
        if "hex" in body:
            await send(node, EP, colour_command(node, body["hex"]))
        if "kelvin" in body:
            await send(node, EP, CC.Commands.MoveToColorTemperature(
                colorTemperatureMireds=round(1e6 / int(body["kelvin"])), transitionTime=T, **OPTS))
    except Exception as err:                        # noqa: BLE001
        log.warning("command %s to node %s failed: %s", body, node, err)
        return web.json_response({"error": str(err)}, status=502)
    return web.json_response({"ok": True})


async def list_presets(_):
    return web.json_response({"presets": [
        {"id": p["id"], "name": p["name"]} for p in presets.load()]})


async def save_preset(request):
    if not matter.client:
        return web.json_response({"error": "matter server not connected"}, status=503)
    name = str((await request.json()).get("name", "")).strip()[:40]
    if not name:
        return web.json_response({"error": "name required"}, status=400)
    lights = {str(n.node_id): s for n in matter.client.get_nodes() if (s := capture(n))}
    if not lights:
        return web.json_response({"error": "no lights available to save"}, status=409)
    p = await presets.upsert(name, lights)
    log.info("saved preset %r (%d lights)", name, len(lights))
    return web.json_response({"id": p["id"], "name": p["name"]})


async def apply_preset(request):
    if not matter.client:
        return web.json_response({"error": "matter server not connected"}, status=503)
    p = next((p for p in presets.load() if p["id"] == request.match_info["pid"]), None)
    if not p:
        return web.json_response({"error": "unknown preset"}, status=404)
    results = await asyncio.gather(
        *(recall(int(nid), snap) for nid, snap in p["lights"].items()), return_exceptions=True)
    failed = [nid for nid, r in zip(p["lights"], results) if isinstance(r, Exception)]
    for nid, r in zip(p["lights"], results):
        if isinstance(r, Exception):
            log.warning("preset %r on node %s failed: %s", p["name"], nid, r)
    return web.json_response({"ok": not failed, "failed": failed}, status=502 if failed else 200)


async def delete_preset(request):
    ok = await presets.delete(request.match_info["pid"])
    return web.json_response({"ok": ok}, status=200 if ok else 404)


async def lifecycle(app):
    session = aiohttp.ClientSession()
    task = asyncio.create_task(matter.run(session))
    yield
    task.cancel()
    await session.close()


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    app = web.Application()
    app.cleanup_ctx.append(lifecycle)
    app.router.add_get("/", index)
    app.router.add_get("/api/state", state)
    app.router.add_post("/api/light/{id}", command)
    app.router.add_get("/api/presets", list_presets)
    app.router.add_post("/api/presets", save_preset)
    app.router.add_post("/api/presets/{pid}/apply", apply_preset)
    app.router.add_delete("/api/presets/{pid}", delete_preset)
    web.run_app(app, host=HOST, port=PORT, access_log=None)


if __name__ == "__main__":
    main()
