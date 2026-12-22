"""Planaby de prueba en el iPhone conectado por cable, desde Windows y sin administrador.

    python tools/iphone.py instalar   LiveContainer descarga la build «dev»; falta elegir «com.alvaro.planaby.app»
    python tools/iphone.py abrir      abre la copia de LiveContainer (nunca la de SideStore)

Lo demás ya lo hace pymobiledevice3 (capturas, toques, registros): ver README, «Desarrollar sin Mac».
Reinicia LiveContainer: cierra la app que tenga abierta dentro.
"""

import asyncio
import plistlib
import sys

from pymobiledevice3.remote.core_device.app_service import AppServiceService
from pymobiledevice3.remote.userspace_tunnel import establish_userspace_rsd

LINKS = {
    "instalar": "livecontainer://install?url=https://github.com/A1VAR0W/Planaby/releases/download/dev/Planaby.ipa",
    "abrir": "livecontainer://livecontainer-launch?bundle-name=com.alvaro.planaby.app",
}


async def open_link(apps: AppServiceService, bundle: str, url: str) -> None:
    # `launch_application` no admite enlaces; `payloadURL` es lo que manda `devicectl --payload-url`.
    await apps.invoke("com.apple.coredevice.feature.launchapplication", {
        "applicationSpecifier": {"bundleIdentifier": {"_0": bundle}},
        "options": {
            "arguments": [],
            "environmentVariables": {},
            "standardIOUsesPseudoterminals": True,
            "startStopped": False,
            "terminateExisting": False,
            "user": {"shortName": "mobile"},
            "platformSpecificOptions": plistlib.dumps({}),
            "payloadURL": {"relative": url},
        },
        "standardIOIdentifiers": {},
    })


async def main(url: str) -> None:
    async with AppServiceService(await establish_userspace_rsd()) as apps:
        # SideStore añade el Team ID al identificador.
        bundle = next((app["bundleIdentifier"] for app in await apps.list_apps()
                       if app["bundleIdentifier"].startswith("com.kdt.livecontainer")), None)
        if bundle is None:
            sys.exit("No encuentro LiveContainer en el iPhone.")
        # Con otra app abierta dentro, LiveContainer pide reiniciarse antes de instalar.
        await apps.launch_application(bundle)
        await asyncio.sleep(3)
        await open_link(apps, bundle, url)


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in LINKS:
        sys.exit(__doc__)
    asyncio.run(asyncio.wait_for(main(LINKS[sys.argv[1]]), 60))
