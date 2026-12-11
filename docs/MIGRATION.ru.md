# Переезд на L×Box из WireGuard и AmneziaVPN

[English](MIGRATION.md)

Туннели WireGuard и серверы AmneziaWG работают в L×Box без изменений: тот же
ключ, тот же сервер. Переносится сам конфиг, сервер настраивать заново не
нужно. Снимки сделаны на WireGuard 1.0.20260315 и AmneziaVPN 5.1.1; данные на
них выдуманные, ключи и адреса закрыты.

Самый короткий путь — исходный конфиг, который выдал провайдер или
администратор: файл `.conf`, QR-код или ключ `vpn://`. Если он сохранился,
добавьте его в L×Box сразу, разделы ниже не нужны:

- файл — **Servers** → **⋮** → **Import from file…**;
- QR-код — **Servers** → **⋮** → **Scan QR code**;
- текст или ключ — вставьте в поле **Subscription URL or proxy link** вверху
  экрана **Servers** и нажмите **+**.

## Из WireGuard

У отдельного туннеля в WireGuard нет кнопок «Поделиться» и QR-кода. Наружу
приложение отдаёт только все туннели сразу, одним zip-архивом. Архив L×Box
не открывает: файлы `.conf` из него сначала извлекают.

### Шаг 1. Выгрузить туннели в архив

В WireGuard: **⋮** → **Settings** → **Export tunnels to zip file**. Архив
`wireguard-export.zip` ложится в папку «Загрузки» (Download). Если на телефоне
стоит блокировка экрана, WireGuard попросит её снять.

<img src="screenshots/migration/wg-1-tunnels.jpg" width="240" alt="Список туннелей в WireGuard"/>
<img src="screenshots/migration/wg-2-export.jpg" width="240" alt="Настройки WireGuard, пункт Export tunnels to zip file"/>
<img src="screenshots/migration/wg-3-saved.jpg" width="240" alt="WireGuard сообщает, куда сохранён архив"/>

### Шаг 2. Извлечь файлы .conf из архива

В приложении «Файлы» откройте «Загрузки» и нажмите на `wireguard-export.zip`:
архив откроется как папка, в ней по файлу `.conf` на туннель. Долгим нажатием
выделите нужные файлы → **⋮** → **Extract to…** → выберите «Загрузки» →
**Extract**. Файлы `.conf` появятся рядом с архивом.

<img src="screenshots/migration/files-1-zip-opened.jpg" width="240" alt="Архив открыт в приложении Файлы, внутри Home.conf и Work.conf"/>
<img src="screenshots/migration/files-2-extract-to.jpg" width="240" alt="Оба файла выделены, в меню пункт Extract to"/>
<img src="screenshots/migration/files-3-extract-here.jpg" width="240" alt="Выбор папки Загрузки и кнопка Extract"/>
<img src="screenshots/migration/files-4-extracted.jpg" width="240" alt="Home.conf и Work.conf в папке Загрузки"/>

### Шаг 3. Добавить файлы в L×Box

В L×Box: **Servers** → **⋮** → **Import from file…** → выберите файл
`.conf`. Узел получает имя файла и появляется в списке. Если выбрать
несколько файлов сразу, L×Box предложит положить их в одну папку.

<img src="screenshots/migration/lxbox-1-import-menu.jpg" width="240" alt="Меню экрана Servers, пункт Import from file"/>
<img src="screenshots/migration/lxbox-2-pick-conf.jpg" width="240" alt="Выбор файла: Home.conf и Work.conf"/>
<img src="screenshots/migration/lxbox-3-imported.jpg" width="240" alt="Узлы Home и Work в списке Servers"/>
<img src="screenshots/migration/lxbox-4-node.jpg" width="240" alt="Экран узла Home"/>

## Из AmneziaVPN

У сервера, добавленного в AmneziaVPN ключом, приложение не показывает ни
ключ, ни конфиг, ни QR-код. Резервная копия AmneziaVPN (`.backup`)
зашифрована, L×Box её не читает. Поэтому переносится исходный ключ
`vpn://` — тот, что вы получили от провайдера или администратора.

Вставьте ключ в поле **Subscription URL or proxy link** вверху экрана
**Servers** и нажмите **+**. Если ключ сохранён файлом, подойдёт и
**Servers** → **⋮** → **Import from file…**. Узел получает имя сервера из
ключа — то, что AmneziaVPN показывает в списке серверов.

<img src="screenshots/migration/lxbox-5-key-in-field.jpg" width="240" alt="Ключ vpn:// вставлен в поле на экране Servers"/>
<img src="screenshots/migration/lxbox-6-key-added.jpg" width="240" alt="Узел Work из ключа в списке Servers"/>
<img src="screenshots/migration/lxbox-7-key-node.jpg" width="240" alt="Экран узла Work, протокол AmneziaWG"/>

L×Box переносит из ключа только серверы AmneziaWG и WireGuard; остальные
протоколы AmneziaVPN (OpenVPN, Xray и другие) из ключа пропускаются.

## Что не получится

- Забрать туннели из WireGuard или AmneziaVPN без участия человека: оба
  приложения хранят конфиги в своей закрытой папке, другим приложениям
  Android туда доступа не даёт.
- Открыть zip-архив в L×Box: на архив L×Box отвечает «This is a zip archive.
  Extract the .conf files from it first, then import them.»

  <img src="screenshots/migration/lxbox-8-zip-refused.jpg" width="240" alt="Сообщение L×Box о zip-архиве"/>
- Открыть файл `.conf` из «Файлов» сразу в L×Box через «Открыть с помощью»
  или «Поделиться»: L×Box в этих списках нет, файл добавляется через
  **Import from file…**.
