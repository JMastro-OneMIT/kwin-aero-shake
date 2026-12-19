import QtQuick
import org.kde.kwin as KWin

Item {
    id: root

    readonly property int shakeWindowMs: 650
    readonly property int minDeltaPx: 25
    readonly property int reversalsNeeded: 3
    readonly property int cooldownMs: 700
    readonly property int animDurationMs: 220
    readonly property int frameMs: 16

    // Each entry: { win, origX, origY, width, height }
    property var minimizedByShake: []
    property real lastTriggerTime: 0

    function easeOutCubic(t) {
        return 1 - Math.pow(1 - t, 3);
    }

    function easeInCubic(t) {
        return t * t * t;
    }

    function isEligible(win, active) {
        if (!win || win === active) return false;
        if (!win.normalWindow) return false;
        if (win.skipTaskbar || win.keepAbove) return false;
        if (active.desktops && win.desktops) {
            const sameDesktop = active.desktops.some(d => win.desktops.includes(d));
            if (!sameDesktop) return false;
        }
        if (active.output && win.output && active.output !== win.output) {
            return false;
        }
        return true;
    }

    function animateY(win, startX, startY, targetY, w, h, easingFn, onDone) {
        const obj = animComponent.createObject(root, {
            targetWin: win,
            startX: startX,
            startY: startY,
            targetY: targetY,
            winWidth: w,
            winHeight: h,
            startTime: Date.now(),
            useEaseIn: easingFn === "in",
            onFinishedCallback: onDone
        });
        if (obj) {
            obj.running = true;
        } else if (onDone) {
            onDone();
        }
    }

    function toggleAeroShake(active) {
        const now = Date.now();
        if (now - lastTriggerTime < cooldownMs) return;
        lastTriggerTime = now;

        // Restore: slide back up to original Y
        if (minimizedByShake.length > 0) {
            const items = minimizedByShake.slice();
            minimizedByShake = [];
            for (let i = 0; i < items.length; i++) {
                const item = items[i];
                const win = item.win;
                if (!win || win.deleted) continue;

                const area = KWin.Workspace.clientArea(KWin.Workspace.FullScreenArea, win);
                const startY = area.y + area.height;
                win.frameGeometry = Qt.rect(item.origX, startY, item.width, item.height);
                win.minimized = false;
                animateY(win, item.origX, startY, item.origY, item.width, item.height, "out", null);
            }
            return;
        }

        // Minimize: slide down to bottom edge, then set minimized = true
        const windows = KWin.Workspace.windowList();
        const saved = [];
        for (let i = 0; i < windows.length; i++) {
            const win = windows[i];
            if (!isEligible(win, active) || win.minimized) continue;

            const g = win.frameGeometry;
            const area = KWin.Workspace.clientArea(KWin.Workspace.FullScreenArea, win);
            const targetY = area.y + area.height;
            const entry = { win: win, origX: g.x, origY: g.y, width: g.width, height: g.height };
            saved.push(entry);

            animateY(win, g.x, g.y, targetY, g.width, g.height, "in", function() {
                if (win && !win.deleted) {
                    win.minimized = true;
                    win.frameGeometry = Qt.rect(entry.origX, entry.origY, entry.width, entry.height);
                }
            });
        }
        minimizedByShake = saved;
    }

    function attachShakeListener(win) {
        if (!win || !win.normalWindow) return;

        let lastX = null;
        let lastDir = 0;
        let flips = [];

        win.frameGeometryChanged.connect(() => {
            if (!win.move) {
                lastX = null;
                lastDir = 0;
                flips = [];
                return;
            }

            const x = win.frameGeometry.x;
            if (lastX === null) {
                lastX = x;
                return;
            }

            const dx = x - lastX;
            if (Math.abs(dx) < root.minDeltaPx) return;

            const dir = dx > 0 ? 1 : -1;
            lastX = x;

            if (lastDir !== 0 && dir !== lastDir) {
                const now = Date.now();
                flips.push(now);
                flips = flips.filter(t => now - t <= root.shakeWindowMs);
                if (flips.length >= root.reversalsNeeded) {
                    flips = [];
                    root.toggleAeroShake(win);
                }
            }
            lastDir = dir;
        });
    }

    Component {
        id: animComponent

        Timer {
            interval: root.frameMs
            repeat: true
            running: false

            property var targetWin: null
            property real startX: 0
            property real startY: 0
            property real targetY: 0
            property real winWidth: 0
            property real winHeight: 0
            property real startTime: 0
            property bool useEaseIn: false
            property var onFinishedCallback: null

            onTriggered: {
                if (!targetWin || targetWin.deleted) {
                    stop();
                    destroy();
                    return;
                }

                const elapsed = Date.now() - startTime;
                const progress = Math.min(elapsed / root.animDurationMs, 1);
                const eased = useEaseIn ? root.easeInCubic(progress) : root.easeOutCubic(progress);
                const ny = Math.round(startY + (targetY - startY) * eased);
                targetWin.frameGeometry = Qt.rect(startX, ny, winWidth, winHeight);

                if (progress >= 1) {
                    const cb = onFinishedCallback;
                    stop();
                    destroy();
                    if (cb) cb();
                }
            }
        }
    }

    Component.onCompleted: {
        const list = KWin.Workspace.windowList();
        for (let i = 0; i < list.length; i++) {
            attachShakeListener(list[i]);
        }
        KWin.Workspace.windowAdded.connect(attachShakeListener);
    }
}
