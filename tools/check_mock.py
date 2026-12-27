"""Valida la tele simulada con androidtvremote2, el cliente que usa Home Assistant."""
import asyncio, os, tempfile
from androidtvremote2 import AndroidTVRemote, InvalidAuth


async def main():
    d = tempfile.mkdtemp()
    r = AndroidTVRemote("check", f"{d}/c.pem", f"{d}/k.pem", "127.0.0.1", api_port=16466, pair_port=16467)
    await r.async_generate_cert_if_missing()
    try:
        await r.async_connect()
        raise SystemExit("conectó sin emparejar")
    except InvalidAuth:
        print("sin emparejar: rechazado")
    await r.async_start_pairing()
    await r.async_finish_pairing(open("/tmp/mock_tv/code.txt").read())
    await r.async_connect()
    await asyncio.sleep(0.3)
    print(r.is_on, r.device_info, r.volume_info)
    r.send_key_command("HOME"); r.send_text("hola"); r.send_launch_app_command("https://x.test")
    await asyncio.sleep(0.3)
    print(open("/tmp/mock_tv/events.txt").read().split("\n"))

asyncio.run(main())
