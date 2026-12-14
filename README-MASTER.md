# «Мастер аккаунт» — приложение владельца GAC T51

## Как устроено

```
Телефон (Flutter) ──HTTPS──> сервер лицензий (Master.java) <──HTTPS── агент на машине (MasterAgent.dex, root)
   токен владельца              очередь команд, статус           токен = sha256(sha256(device.key)|agent)
```

- **Агент** (`C:\Users\user\android-build\master-agent`, на флешке `usb-stick\master-agent`):
  раз в 30 с (раз в 5 с, пока приложение открыто) отправляет состояние и забирает команды.
  Работает только при `license.status = active`; ключ устройства не покидает машину.
- **Сервер**: `license-server\src\Master.java`, подключён в `LicenseServer.handle`, добавлен в `Dockerfile`.
  Хранит только sha256 токенов телефонов (поле `owners` у машины, до 5 телефонов).
  Отзыв лицензии в боте сразу отключает все телефоны и агента.
- **Привязка**: агент показывает на ГУ уведомление с 6-значным кодом (10 минут).
  Первый код — сразу, пока у машины нет владельца; новый — из меню приложения
  «Код для нового телефона» или `sh /data/adb/d-fix/master-agent.sh code` на машине.
  Неверные коды: не больше 10 попыток в час с одного IP.

## API

| Кто | Метод | Путь |
|---|---|---|
| агент | POST | `/api/v1/agent/sync` `{serial, token, state, results, wantCode}` |
| телефон | POST | `/api/v1/app/pair` `{code, name}` → `{token, serial}` |
| телефон | GET | `/api/v1/app/state` |
| телефон | POST/GET | `/api/v1/app/cmd` `{type, value}` / `?id=` |
| телефон | POST | `/api/v1/app/unpair` |

Команды: `lock`, `unlock`, `hvac_on`, `hvac_off`, `hvac_temp`, `locate`, `pair_code`.

## Функции (проверено на машине ee51f9ba6b9edcd, 03.12.2026)

- Пробег ДВС/электро (0x216003f2 / 0x216003f1), скорость.
- Замки: команда 0x21401506 (2 закрыть, 1 открыть), состояние 0x2140027a (1 = закрыто). Это та же кнопка, что на нижней панели ГУ.
- Температура климата: 0x2560013d (float, зоны 1 водитель и 4 пассажир), 16–32 °C, шаг 0.5.
  Свойство «климат вкл/выкл» не найдено, поэтому такой кнопки нет.
- Местоположение: последняя точка GPS из dumpsys location.
- Стандартные DOOR_LOCK / HVAC_* из AOSP на этой машине — заглушки: значения не совпадают с реальными.
- Запись свойств идёт через ICarProperty (CarSet.java), потому что cmd car_service на Android 12 умеет только читать.
- Код привязки показывается на экране «Активация» (агент открывает его сам).
## Сборка

- Агент: `powershell -File C:\Users\user\android-build\master-agent\build.ps1`
- APK: `flutter build apk --release` в `C:\Users\user\android-build\master_app`
  (Flutter: `C:\Users\user\flutter`, JAVA_HOME = `C:\Users\user\android-build\jdk`).
  Сейчас подпись debug-ключом Flutter. Для раздачи клиентам укажите свой keystore в `android/app/build.gradle(.kts)`.
- iOS: нужен Mac с Xcode и аккаунт Apple Developer (99 $/год, для установки на чужие iPhone
  через TestFlight / App Store). На Mac: поставить Flutter и CocoaPods, скопировать папку `master_app`, затем
  `flutter pub get`, `cd ios && pod install`, открыть `ios/Runner.xcworkspace`, выбрать Team и
  Bundle ID (`uz.aion.masterAccount`), потом `flutter build ipa`.

## Автозапуск

Ядро r29 (gac-run.sh, часть `master`) запускает агента при загрузке и перезапускает его.
