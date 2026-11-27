# mikrotik-backup-nextcloud

Daily backup of **MikroTik RouterOS** configurations to **Nextcloud** (or any WebDAV storage) from a Linux box.

- Pulls `/export terse` from every router over SSH (key auth, read-only user)
- Uploads a new `.rsc` **only when the configuration changed**, so the Nextcloud folder doubles as a change history
- Optional encrypted binary `.backup`
- Uses a Nextcloud **app password**, never the main account password
- Local copies with retention; exit code ≠ 0 if any router fails (good for cron mail / monitoring)
- Plain bash + `ssh` + `curl`; works with RouterOS v6 and v7, CHR included

> بکاپ خودکار روزانه‌ی کانفیگ روترهای میکروتیک و ارسال به فضای ابری Nextcloud. [راهنمای فارسی پایین صفحه](#راهنمای-فارسی)

## 1. Read-only user on each router

On the backup server:

```bash
ssh-keygen -t ed25519 -f /root/.ssh/id_ed25519 -N ''
cat /root/.ssh/id_ed25519.pub    # copy this line
```

On each router (Terminal), create a group that can read and run `/export` but not change anything:

```
/user group add name=backup policy=ssh,read,sensitive,ftp
/user add name=backup group=backup password="LONG-RANDOM-PASSWORD"
```

Policies that are not listed are not granted, so this user cannot change the configuration.

Upload `id_ed25519.pub` to the router (Winbox *Files*, drag & drop), then:

```
/user ssh-keys import public-key-file=id_ed25519.pub user=backup
```

> `sensitive` is only needed with `show-sensitive`; `ftp` is only needed for `BINARY_BACKUP=yes`
> (download of the `.backup` file). Creating a binary backup may also require more rights on your
> RouterOS version — test it, and keep it off unless you need it.

Test: `ssh -i /root/.ssh/id_ed25519 backup@192.168.88.1 "/export terse" | head`

## 2. Install

```bash
sudo curl -fsSL -o /usr/local/bin/mikrotik-backup.sh \
  https://raw.githubusercontent.com/amissboy/mikrotik-backup-nextcloud/main/mikrotik-backup.sh
sudo chmod 755 /usr/local/bin/mikrotik-backup.sh

sudo curl -fsSL -o /etc/mikrotik-backup.conf \
  https://raw.githubusercontent.com/amissboy/mikrotik-backup-nextcloud/main/mikrotik-backup.conf.example
sudo chmod 600 /etc/mikrotik-backup.conf
sudo nano /etc/mikrotik-backup.conf
```

Nextcloud app password: **Settings → Security → Devices & sessions → Create new app password**.

Dry run (export + compare, no upload), then a real run:

```bash
sudo mikrotik-backup.sh -n
sudo mikrotik-backup.sh
```

## 3. Schedule

```bash
echo '30 2 * * * root /usr/local/bin/mikrotik-backup.sh >> /var/log/mikrotik-backup.log 2>&1' | sudo tee /etc/cron.d/mikrotik-backup
```

## Restore

- **Text export**: on a reset router, upload the `.rsc` and run `/import file-name=core-router_2026-11-27_0230.rsc`
  (review it first; without `show-sensitive` you must set passwords/keys again).
- **Binary backup**: only on the *same* device/model: upload and `/system backup load name=... password=...`.

## Security notes

- Keep `/etc/mikrotik-backup.conf` at `chmod 600`.
- With `show-sensitive`, exports contain PPP/VPN secrets and Wi-Fi keys: keep the Nextcloud folder private,
  enable 2FA on the account and server-side encryption if available.
- Restrict the router's SSH service to the backup server's IP: `/ip service set ssh address=10.0.0.5/32`.

---

## راهنمای فارسی

این اسکریپت هر شب از کانفیگ همه‌ی روترهای میکروتیک بکاپ متنی می‌گیرد و فقط در صورت تغییر کانفیگ، نسخه‌ی جدید را روی فضای ابری Nextcloud آپلود می‌کند. به این ترتیب پوشه‌ی فضای ابری، تاریخچه‌ی تغییرات شبکه هم می‌شود.

۱. روی هر روتر یک کاربر فقط‌خواندنی با کلید SSH بسازید (دستورهای بخش ۱).
۲. اسکریپت و فایل تنظیمات را نصب کنید، فهرست روترها و آدرس Nextcloud را وارد کنید و برای اتصال، «رمز برنامه (App password)» بسازید.
۳. با `-n` تست کنید و سپس آن را در cron زمان‌بندی کنید.

فضای ابری Nextcloud با دسترسی پایدار از ایران: [hermitweb.ir/services/cloud-storage](https://hermitweb.ir/services/cloud-storage/) ·
پشتیبانی شبکه و میکروتیک: [hermitweb.ir/services/network-support](https://hermitweb.ir/services/network-support/)

## License

MIT © HermitWeb
