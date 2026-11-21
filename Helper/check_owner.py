#!/usr/bin/env python3
"""Dice quali lampadine Tapo (TPAP) appartengono a un'email.

Le lampadine annunciano in rete l'md5 dell'account proprietario: lo script lo confronta
in locale con l'email inserita. La password non serve e nessun dato lascia la rete locale.

    ~/Library/Application\\ Support/TapoTune/venv/bin/python Helper/check_owner.py
"""
import asyncio
import hashlib

from kasa import Discover


async def owners() -> dict:
    found = {}

    def collect(dev):
        tpap = getattr(getattr(dev, "config", None), "connection_type", None)
        owner = getattr(getattr(tpap, "tpap", None), "owner", None)
        if owner:
            found[dev.host] = (owner.lower(), getattr(dev, "model", "?"))

    devices = await Discover.discover(discovery_timeout=4)
    for dev in devices.values():
        collect(dev)
    return found


def main() -> None:
    email = input("Email account Tapo (o numero di telefono): ").strip()
    candidates = {email, email.lower()} | ({f"{email}@tplink.id"} if "@" not in email else set())
    hashes = {hashlib.md5(c.encode()).hexdigest() for c in candidates}
    bulbs = asyncio.run(owners())
    if not bulbs:
        print("Nessuna lampadina TPAP trovata in rete.")
        return
    for ip, (owner, model) in sorted(bulbs.items()):
        mark = "TUA" if owner in hashes else "altro account"
        print(f"{ip:15}  {model:12}  {mark}")


if __name__ == "__main__":
    main()
