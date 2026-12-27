# Control TV

App de iPhone (iOS 17 o posterior) que maneja una tele con Google TV o Android TV por Wi-Fi, con widgets y botones para el Centro de Control.

- `App/`: protocolo de la tele, emparejamiento e interfaz.
- `Widget/`: widgets. Sus botones se ejecutan en el proceso de la app (`Shared/Intents.swift`).
- `tools/mock_tv.py`: tele simulada para las pruebas.
- Cada push a `main` corre las pruebas y deja `ControlTV.ipa` (sin firmar) en Actions.
