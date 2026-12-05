# Synced Icons-Only Task Manager for Plasma 6

A replacement for KDE Plasma's Icons-Only Task Manager. Every panel that uses it
shares one live task list, so pinned apps, open windows, grouping and drag order
stay the same everywhere.

You compile only this widget, not Plasma.

| Tested on | Result |
| --- | --- |
| Fedora 45 KDE, Plasma 6.8.4 | Builds and works |
| Plasma 6.8.2 and 6.8.3 source | Project generation only; not built |

## Install (Fedora 45)

These steps are for the regular KDE edition, not Kinoite.

### 1. Update, then reboot

```bash
sudo dnf upgrade --refresh
```

### 2. Install build tools and headers

```bash
sudo dnf install git gcc-c++ cmake extra-cmake-modules \
  qt6-qtbase-devel qt6-qtdeclarative-devel \
  kf6-kconfig-devel kf6-kcoreaddons-devel kf6-kglobalaccel-devel kf6-ki18n-devel \
  kf6-kio-devel kf6-knotifications-devel kf6-kservice-devel kf6-kwindowsystem-devel \
  kf6-kxmlgui-devel libplasma-devel plasma-activities-devel plasma-activities-stats-devel \
  plasma-workspace-devel libksysguard-devel libxcb-devel
```

### 3. Build and install

Run these from the folder that holds this repo.

```bash
VER="$(plasmashell --version | awk '{print $2}')"
bash ./make-synctasks-standalone.sh "$VER" ~/synctasks
cmake -S ~/synctasks -B ~/synctasks/build \
  -DCMAKE_INSTALL_PREFIX=/usr -DKDE_INSTALL_USE_QT_SYS_PATHS=ON &&
cmake --build ~/synctasks/build -j"$(nproc)" 2>&1 | tee ~/synctasks-build.log
```

If the build finishes without errors:

```bash
sudo cmake --install ~/synctasks/build
```

### 4. Copy your pins (first install only)

Do this **before** adding the new widget, or it starts with the default pins.

```bash
cp ~/.config/plasma-org.kde.plasma.desktop-appletsrc ~/appletsrc.bak
grep '^launchers=' ~/.config/plasma-org.kde.plasma.desktop-appletsrc
```

Copy the text after `launchers=` from the line with the pins you want, then:

```bash
kwriteconfig6 --file synctasksrc --group General --key launchers 'PASTE_VALUE_HERE'
systemctl --user restart plasma-plasmashell
```

### 5. Swap the widgets

On each panel, remove **Icons-Only Task Manager** and add
**Synced Icons-Only Task Manager**.

## After a Plasma update

The widget relies on Plasma internals, so rebuild it after upgrading Plasma.
Your pins are kept in `~/.config/synctasksrc`.

```bash
rm -rf ~/synctasks
```

Then repeat step 3, including the install, and restart Plasma:

```bash
systemctl --user restart plasma-plasmashell
```

A new Plasma release can change the code the script patches. If so, the script
stops with a `patch failed` message and needs updating.

## Uninstall

1. On each panel, remove the synced widget and add the stock one back.
2. Remove the installed files and saved pins:

```bash
sudo xargs rm -f < ~/synctasks/build/install_manifest.txt
rm -f ~/.config/synctasksrc
systemctl --user restart plasma-plasmashell
```

## Troubleshooting

| Symptom | What to do |
| --- | --- |
| `warning: refs/tags/v… is not a commit!` | Harmless |
| `No Qt5 qmake executable found` | You have an old copy of the script. Use the one in this repo |
| CMake can't find a package | Install the matching `-devel` package |
| Compiler error | `grep -m5 -B3 -A8 'error:' ~/synctasks-build.log` |
| Widget fails to load | `journalctl --user -u plasma-plasmashell -f` |

## Known limitations

- Every panel lists windows from all screens.
- The filter, sorting and grouping-mode options in the settings dialog have no
  effect on the shared list. To change them, edit the `SharedTasks.qml` section
  of the script and rebuild.
- **Pin to Task Manager** in the app launcher doesn't recognize this widget's ID.
  Right-click a running app on the panel to pin it.
- Pins survive a restart. The order of unpinned windows is not saved.

## How it works

Plasma runs its widgets on one shared QML engine. The script copies the stock
task manager source and moves its `TasksModel` into a QML singleton
(`SharedTasks.qml`), so all panels read and change the same object. A small C++
class (`SyncStore`) saves pins and ungrouping choices to
`~/.config/synctasksrc`.

## License

The widget is derived from KDE's
[plasma-desktop](https://github.com/KDE/plasma-desktop) task manager and is
licensed GPL-2.0-or-later. See `LICENSE`.
