# BetrHome

A home management tool that runs on your own computer, built on the [Frappe Framework](https://frappe.io/framework) (version 16) and its official [Docker setup](https://github.com/frappe/frappe_docker).

## What you need

- Windows with [Docker Desktop](https://www.docker.com/products/docker-desktop/) (Linux containers) and [Git](https://git-scm.com/)
- About 25 GB of free disk space, because each Frappe image takes about 6 GB

If Windows refuses to run the scripts, allow local scripts once for your user:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

## The three scripts

Run them in PowerShell from this folder.

| Script | What it does |
| --- | --- |
| `.\scripts\install.ps1` | Builds the Frappe image, starts the containers and creates the site. Safe to run again. |
| `.\scripts\update.ps1` | Updates Frappe to the newest version 16 release. |
| `.\scripts\add-module.ps1 wine_cellar` | Installs the module in `apps\wine_cellar`, or deploys your changes to it. Add `-New` to create an empty module first. |

After the installation, open <http://localhost:8080> and sign in as `Administrator`. The password is `ADMIN_PASSWORD` in the file `.env`. Use `-Port` with `install.ps1` to choose another port.

`update.ps1` and `add-module.ps1` build the new image while BetrHome keeps running. Then they stop it, back up the site to `backups\`, migrate it and start it again. If that fails, they put the previous version and the backup back.

## How it fits together

- **Modules are Frappe apps.** Each one has its own folder in `apps\`, with its data models, screens and logic. All of them live in this one repository.
- **Frappe's own code is never changed.** It is fetched when the image is built, so an update can't overwrite your work.
- **Containers are disposable.** The code is part of the image, and changes made inside a running container are lost. The data is in the Docker volumes `betrhome_db-data` and `betrhome_sites`.
- **`.env` holds the passwords and settings of this computer.** It stays out of Git, so keep a copy somewhere safe. The backups contain your data and the site's encryption key, so they stay out of Git too.
- **`docker\frappe_docker.version`** pins the release of Frappe's Docker setup. Change it to move to a newer [release for Frappe 16](https://github.com/frappe/frappe_docker/releases) (the tags that end in `+f16`), then run `update.ps1`.

By default only this computer can open BetrHome. To open it from other devices at home, remove `127.0.0.1:` from `HTTP_PUBLISH_PORT` in `.env` and run `install.ps1` again.
