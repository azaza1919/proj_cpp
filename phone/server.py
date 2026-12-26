import asyncio
import json
import secrets
import time
from pathlib import Path
from aiohttp import web, WSMsgType

rooms = {}
page = Path(__file__).with_name("index.html").read_text()


async def controller(request):
    return web.Response(text=page, content_type="text/html", headers={
        "Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
        "X-Robots-Tag": "noindex", "X-Frame-Options": "DENY",
        "Content-Security-Policy": "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src wss://sendloveanalyze.site",
    })


async def connect(request):
    origin = request.headers.get("Origin")
    if origin and origin != "https://sendloveanalyze.site":
        raise web.HTTPForbidden()
    ws = web.WebSocketResponse(heartbeat=15, max_msg_size=512, compress=False)
    await ws.prepare(request)
    try:
        hello = await ws.receive_str(timeout=8)
        if hello == "host" and len(rooms) < 100:
            token = secrets.token_urlsafe(24)
            room = rooms[token] = {"host": ws, "phone": None}
            try:
                await ws.send_str("room " + token)
                async for msg in ws:
                    if msg.type == WSMsgType.TEXT and msg.data == "ping":
                        await ws.send_str("pong")
            finally:
                rooms.pop(token, None)
                if room["phone"] is not None:
                    await room["phone"].close(code=4001)
        elif hello.startswith("join "):
            room = rooms.get(hello[5:])
            if not room or room["phone"] is not None:
                await ws.send_str("unavailable")
                return ws
            room["phone"] = ws
            host = room["host"]
            try:
                await host.send_str("connected")
                await ws.send_str("ready")
                start, count = time.monotonic(), 0
                async for msg in ws:
                    if msg.type != WSMsgType.TEXT:
                        break
                    if time.monotonic() - start > 1:
                        start, count = time.monotonic(), 0
                    count += 1
                    if count > 180:
                        break
                    event = json.loads(msg.data)
                    if not isinstance(event, list) or len(event) != 3:
                        break
                    kind, x, y = event
                    if kind not in ("start", "move", "end", "clear", "cancel"):
                        break
                    if not all(type(v) in (float, int) and 0 <= v <= 1 for v in (x, y)):
                        break
                    await host.send_str(msg.data)
            finally:
                if not host.closed:
                    await host.send_str("disconnected")
                room["phone"] = None
    except (asyncio.TimeoutError, ConnectionError, TypeError, ValueError):
        pass
    return ws


app = web.Application()
app.router.add_get("/gestures/", controller)
app.router.add_get("/gestures/ws", connect)
web.run_app(app, host="127.0.0.1", port=8794, access_log=None)
