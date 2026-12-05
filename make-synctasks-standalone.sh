#!/usr/bin/env bash
# Standalone build of the synced task manager: fetches only the widget's source
# and creates a small CMake project that compiles that one plugin.
# Usage: bash make-synctasks-standalone.sh [PLASMA_VERSION] [OUTPUT_DIR]
# SPDX-License-Identifier: GPL-2.0-or-later
# Confirmed working on Fedora 45 with Plasma 6.8.4.
set -euo pipefail

VER="${1:-$(plasmashell --version 2>/dev/null | awk '{print $2}')}"
[ -n "$VER" ] || { echo "Pass your Plasma version, e.g. 6.8.4" >&2; exit 1; }
OUT="$(realpath -m "${2:-synctasks-$VER}")"
[ ! -e "$OUT" ] || { echo "$OUT already exists; remove it first" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone -q --depth 1 --filter=blob:none --sparse --branch "v$VER" \
    https://github.com/KDE/plasma-desktop.git "$WORK/src"
cd "$WORK/src"
git sparse-checkout set applets/taskmanager applets/icontasks kcms/recentFiles

SRC=applets/taskmanager
DST=applets/synctasks
cp -r "$SRC" "$DST"
cp applets/icontasks/metadata.json "$DST/metadata.json"

cat > "$DST/syncstore.h" <<'CPP'
// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once

#include <KConfigGroup>
#include <QObject>
#include <QStringList>
#include <qqmlregistration.h>

// Small persistent store (~/.config/synctasksrc) shared by every instance.
class SyncStore : public QObject
{
    Q_OBJECT
    QML_ELEMENT

public:
    using QObject::QObject;

    Q_INVOKABLE bool contains(const QString &key) const;
    Q_INVOKABLE QStringList read(const QString &key) const;
    Q_INVOKABLE void write(const QString &key, const QStringList &value);

private:
    KConfigGroup group() const;
};
CPP

cat > "$DST/syncstore.cpp" <<'CPP'
// SPDX-License-Identifier: GPL-2.0-or-later
#include "syncstore.h"

#include <KSharedConfig>

KConfigGroup SyncStore::group() const
{
    return KSharedConfig::openConfig(QStringLiteral("synctasksrc"), KConfig::SimpleConfig)->group(QStringLiteral("General"));
}

bool SyncStore::contains(const QString &key) const
{
    return group().hasKey(key);
}

QStringList SyncStore::read(const QString &key) const
{
    return group().readEntry(key, QStringList());
}

void SyncStore::write(const QString &key, const QStringList &value)
{
    KConfigGroup config = group();
    config.writeEntry(key, value);
    config.sync();
}
CPP

cat > "$DST/qml/SharedTasks.qml" <<'QML'
// SPDX-License-Identifier: GPL-2.0-or-later
pragma Singleton

import QtQuick
import org.kde.taskmanager as TaskManager
import plasma.applet.local.synctasks

// One instance per plasmashell process, so every panel sees the same model.
QtObject {
    id: shared

    property bool ready: false

    readonly property SyncStore store: SyncStore {}
    readonly property TaskManager.ActivityInfo activityInfo: TaskManager.ActivityInfo {}

    readonly property TaskManager.TasksModel model: TaskManager.TasksModel {
        activity: shared.activityInfo.currentActivity

        filterByScreen: false              // every panel lists every window
        filterByCurrentVirtualDesktop: true
        filterByActivity: true

        sortMode: TaskManager.TasksModel.SortManual
        separateLaunchers: true
        launchInPlace: true
        hideActivatedLaunchers: true
        groupMode: TaskManager.TasksModel.GroupApplications
        groupInline: false
        groupingWindowTasksThreshold: -1

        onLauncherListChanged: if (shared.ready) shared.store.write("launchers", launcherList)
        onGroupingAppIdBlacklistChanged: if (shared.ready) shared.store.write("groupingAppIdBlacklist", groupingAppIdBlacklist)
        onGroupingLauncherUrlBlacklistChanged: if (shared.ready) shared.store.write("groupingLauncherUrlBlacklist", groupingLauncherUrlBlacklist)
    }

    // The first instance to load supplies defaults for anything not yet saved.
    function init(defaultLaunchers) {
        if (ready) {
            return;
        }
        model.launcherList = store.contains("launchers") ? store.read("launchers") : defaultLaunchers;
        model.groupingAppIdBlacklist = store.read("groupingAppIdBlacklist");
        model.groupingLauncherUrlBlacklist = store.read("groupingLauncherUrlBlacklist");
        ready = true;
        store.write("launchers", model.launcherList);
    }
}
QML

python3 -I - "$DST" <<'PY'
import json, pathlib, re, sys

dst = pathlib.Path(sys.argv[1])
ID = "local.synctasks"

def must_replace(text, old, new, what, count=1):
    if text.count(old) < 1:
        sys.exit(f"patch failed, upstream code changed: {what}")
    return text.replace(old, new, count)

def block_span(text, header):
    start = text.find(header)
    if start < 0:
        sys.exit(f"patch failed, block not found: {header}")
    depth, i = 0, text.index("{", start)
    while True:
        depth += {"{": 1, "}": -1}.get(text[i], 0)
        if depth == 0:
            return start, i + 1
        i += 1

# metadata
meta = json.loads((dst / "metadata.json").read_text())
plugin = {k: v for k, v in meta["KPlugin"].items() if not k.startswith(("Name[", "Description["))}
plugin.update(Id=ID, Name="Synced Icons-Only Task Manager",
              Description="Icon task bar that stays identical on every panel")
meta["KPlugin"] = plugin
meta.pop("X-Plasma-RootPath", None)
(dst / "metadata.json").write_text(json.dumps(meta, indent=4) + "\n")

# build file
cm = (dst / "CMakeLists.txt").read_text()
cm = "\n".join(l if "TRANSLATION_DOMAIN" in l else l.replace("org.kde.plasma.taskmanager", ID)
               for l in cm.split("\n"))
cm = must_replace(cm, f"plasma_add_applet({ID}",
    "set_source_files_properties(qml/SharedTasks.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)\n\n"
    f"plasma_add_applet({ID}", "plasma_add_applet")
cm = must_replace(cm, "        qml/Task.qml\n", "        qml/Task.qml\n        qml/SharedTasks.qml\n", "QML list")
cm = must_replace(cm, "        backend.cpp\n", "        backend.cpp\n        syncstore.cpp\n", "C++ list")
(dst / "CMakeLists.txt").write_text(cm)

# module name and the icons-only switch
for f in (dst / "qml").rglob("*"):
    if f.suffix in (".qml", ".js"):
        t = f.read_text()
        t = t.replace("plasma.applet.org.kde.plasma.taskmanager", f"plasma.applet.{ID}")
        t = re.sub(r'(?:tasks\.plasmoid|Plasmoid)\.pluginName === "org\.kde\.plasma\.icontasks"', "true", t)
        t = re.sub(r'(?:tasks\.plasmoid|Plasmoid)\.pluginName !== "org\.kde\.plasma\.icontasks"', "false", t)
        f.write_text(t)

# main.qml: swap the private model for the shared one
main = dst / "qml" / "main.qml"
t = main.read_text()
a, b = block_span(t, "readonly property TaskManager.TasksModel tasksModel: TaskManager.TasksModel {")
t = t[:a] + "readonly property TaskManager.TasksModel tasksModel: TaskManagerApplet.SharedTasks.model" + t[b:]

# stop per-widget config from overriding the shared lists
i = t.find("function onLaunchersChanged()")
if i < 0:
    sys.exit("patch failed: onLaunchersChanged not found")
a = t.rfind("Connections {", 0, i)
_, b = block_span(t[a:], "Connections {")
t = t[:a] + t[a + b:]

t = must_replace(t, "        TaskManagerApplet.TaskTools.taskManagerInstanceCount += 1;\n",
    "        TaskManagerApplet.SharedTasks.init(Plasmoid.configuration.launchers);\n"
    "        taskRepeater.model = tasksModel;\n"
    "        TaskManagerApplet.TaskTools.taskManagerInstanceCount += 1;\n", "Component.onCompleted")
main.write_text(t)
PY


# assemble the standalone project
mkdir -p "$OUT/kcms/recentFiles"
cp -r "$DST" "$OUT/applet"
cp kcms/recentFiles/kactivitymanagerd_plugins_settings.kcfg \
   kcms/recentFiles/kactivitymanagerd_plugins_settings.kcfgc "$OUT/kcms/recentFiles/"
cp -r LICENSES "$OUT/" 2>/dev/null || true

cat > "$OUT/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.16)
project(synctasks VERSION 1.0)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(ECM 6.30.0 REQUIRED NO_MODULE)  # the version makes ECM pick Qt 6
set(CMAKE_MODULE_PATH ${ECM_MODULE_PATH})

include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)
include(ECMQtDeclareLoggingCategory)
include(ECMQmlModule)

find_package(Qt6 REQUIRED COMPONENTS Core Qml Quick Widgets DBus)
find_package(KF6 REQUIRED COMPONENTS
    Config CoreAddons GlobalAccel I18n KIO Notifications Service WindowSystem XmlGui)
find_package(Plasma REQUIRED)
find_package(PlasmaActivities REQUIRED)
find_package(PlasmaActivitiesStats REQUIRED)
find_package(LibNotificationManager REQUIRED)
find_package(KSysGuard REQUIRED)

add_definitions(-DQT_NO_CONTEXTLESS_CONNECT)

add_subdirectory(applet)
CMAKE

echo "Project created in $OUT"
echo "Next:"
echo "  cmake -S '$OUT' -B '$OUT/build' -DCMAKE_INSTALL_PREFIX=/usr -DKDE_INSTALL_USE_QT_SYS_PATHS=ON"
echo "  cmake --build '$OUT/build' -j\$(nproc)"
echo "  sudo cmake --install '$OUT/build'"
