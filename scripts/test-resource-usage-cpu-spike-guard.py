#!/usr/bin/env python3
"""Silent regression tests for ResourceUsage CPU spike guards and background CPU thread caps."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parents[1]


class TestResourceUsageCpuSpikeGuard(unittest.TestCase):
    def test_resource_usage_qml_cpu_delta_edge_cases_runtime(self) -> None:
        qs_bin = shutil.which("qs")
        if not qs_bin:
            self.skipTest("qs binary not installed")

        with tempfile.TemporaryDirectory(prefix="alis-cpu-spike-guard-") as tmp:
            tmp_path = Path(tmp)
            # Mount the real ResourceUsage.qml singleton with a minimal qs.modules.common Config stub
            common_dir = tmp_path / "modules" / "common"
            common_dir.mkdir(parents=True, exist_ok=True)
            (common_dir / "qmldir").write_text("singleton Config 1.0 Config.qml\n", encoding="utf-8")
            (common_dir / "Config.qml").write_text(
                "pragma Singleton\nimport QtQuick\nQtObject {\n"
                "    property var options: ({\n"
                "        resources: { updateInterval: 1000, autoStopDelay: 15000, historyLength: 60, monitorGpu: false },\n"
                "        performance: { lowPower: false }\n"
                "    })\n"
                "}\n",
                encoding="utf-8",
            )
            services_dir = tmp_path / "services"
            services_dir.mkdir(parents=True, exist_ok=True)
            (services_dir / "qmldir").write_text("singleton ResourceUsage 1.0 ResourceUsage.qml\n", encoding="utf-8")
            (services_dir / "ResourceUsage.qml").symlink_to(REPO_ROOT / "services" / "ResourceUsage.qml")

            shell_qml = tmp_path / "shell.qml"
            shell_qml.write_text(
                """
import QtQuick
import Quickshell
import qs.modules.common
import qs.services

Scope {
    id: root
    Timer {
        interval: 50
        running: true
        repeat: false
        onTriggered: {
        function fail(msg) {
            console.error("FAIL:", msg)
            Qt.exit(2)
        }
        try {
        // Ensure clean baseline regardless of live /proc/stat FileView load timing
        ResourceUsage.stop()
        ResourceUsage.cpuUsage = 0

        // 1. Cold baseline sample -> does not emit bogus 100%
        ResourceUsage._applyCpuStatText("cpu  1000 0 500 8500 0 0 0 0", 10000)
        if (ResourceUsage.cpuUsage !== 0)
            fail("cold baseline mutated cpuUsage: " + ResourceUsage.cpuUsage)

        // 2. Normal 1000ms window: totalDiff=1000 (200 busy, 800 idle) => 0.20
        ResourceUsage._applyCpuStatText("cpu  1150 0 550 9300 0 0 0 0", 11000)
        if (Math.abs(ResourceUsage.cpuUsage - 0.20) > 0.001)
            fail("normal window expected 0.20, got " + ResourceUsage.cpuUsage)

        // 3. Duplicate unchanged snapshot (totalDiff === 0) => preserves 0.20 (no 0% flicker)
        ResourceUsage._applyCpuStatText("cpu  1150 0 550 9300 0 0 0 0", 12000)
        if (Math.abs(ResourceUsage.cpuUsage - 0.20) > 0.001)
            fail("duplicate snapshot clobbered cpuUsage: " + ResourceUsage.cpuUsage)

        // 4. Collapsed micro-window race (5ms later, 3 busy jiffies, 0 idle jiffies)
        //    Previously spiked cpuUsage straight to 1.0 (100%) and dropped on next poll.
        ResourceUsage._applyCpuStatText("cpu  1153 0 550 9300 0 0 0 0", 11005)
        if (Math.abs(ResourceUsage.cpuUsage - 0.20) > 0.001)
            fail("micro-window caused spike: " + ResourceUsage.cpuUsage)

        // 5. Tiny totalDiff even with large wall-clock delta (delayed async read collision)
        ResourceUsage._applyCpuStatText("cpu  1155 0 550 9300 0 0 0 0", 13000)
        if (Math.abs(ResourceUsage.cpuUsage - 0.20) > 0.001)
            fail("tiny jiffy delta caused spike: " + ResourceUsage.cpuUsage)

        // 6. Real subsequent sample anchored from step 2 baseline: totalDiff=1000, idleDiff=700 => 0.30
        ResourceUsage._applyCpuStatText("cpu  1350 0 650 10000 0 0 0 0", 12500)
        if (Math.abs(ResourceUsage.cpuUsage - 0.30) > 0.001)
            fail("post-skip anchored sample expected 0.30, got " + ResourceUsage.cpuUsage)

        // 7. Non-monotonic Linux NO_HZ_IDLE iowait regression (idleDiff < 0): must clamp to 1.0, never > 1.0
        ResourceUsage._applyCpuStatText("cpu  2350 0 650 9990 0 0 0 0", 14000)
        if (ResourceUsage.cpuUsage > 1.0 || ResourceUsage.cpuUsage < 0.99)
            fail("negative idleDiff not clamped to 1.0: " + ResourceUsage.cpuUsage)

        // 8. idleDiff > totalDiff: must clamp to 0.0, never negative
        ResourceUsage._applyCpuStatText("cpu  2340 0 650 11200 0 0 0 0", 15500)
        if (ResourceUsage.cpuUsage < 0.0 || ResourceUsage.cpuUsage > 0.001)
            fail("excess idleDiff not clamped to 0.0: " + ResourceUsage.cpuUsage)

        // 9. Counter reset/wrap (totalDiff < 0): re-anchors without spiking
        ResourceUsage.cpuUsage = 0.25
        ResourceUsage._applyCpuStatText("cpu  100 0 50 850 0 0 0 0", 17000)
        if (Math.abs(ResourceUsage.cpuUsage - 0.25) > 0.001)
            fail("counter wrap altered cpuUsage: " + ResourceUsage.cpuUsage)

        // 10. Includes steal field (8th column) in total ticks
        ResourceUsage._applyCpuStatText("cpu  200 0 50 1550 0 0 0 200", 18500)
        // totalDiff = (200+50+1550+200) - 1000 = 1000, idleDiff = 700 => 0.30
        if (Math.abs(ResourceUsage.cpuUsage - 0.30) > 0.001)
            fail("steal column sample expected 0.30, got " + ResourceUsage.cpuUsage)

        // 11. Genuine 100% workload over a normal window accurately reports 1.0
        ResourceUsage._applyCpuStatText("cpu  1400 0 50 1550 0 0 0 200", 19500)
        // totalDiff = (1400+50+1550+200) - 2000 = 1200, idleDiff = 0 => 1.0
        if (Math.abs(ResourceUsage.cpuUsage - 1.0) > 0.001)
            fail("genuine 100% workload expected 1.0, got " + ResourceUsage.cpuUsage)

        // 12. Large updateInterval / lowPower caps minTotalTicks at 20 (matches 150ms cap)
        Config.options = ({
            resources: { updateInterval: 60000, autoStopDelay: 15000, historyLength: 60, monitorGpu: false },
            performance: { lowPower: true }
        })
        // 25 ticks over 200ms (10 busy, 15 idle => 0.40) must NOT be starved by unbounded minTotalTicks
        ResourceUsage._applyCpuStatText("cpu  1410 0 50 1565 0 0 0 200", 19700)
        if (Math.abs(ResourceUsage.cpuUsage - 0.40) > 0.001)
            fail("large updateInterval starved valid 25-tick sample: " + ResourceUsage.cpuUsage)

        // 13. Backward wall-clock jump (NTP step): must re-anchor cleanly without bypassing minWindowMs
        ResourceUsage._applyCpuStatText("cpu  1435 0 50 1565 0 0 0 200", 19650)
        if (Math.abs(ResourceUsage.cpuUsage - 0.40) > 0.001)
            fail("backward wall-clock jump spiked cpuUsage: " + ResourceUsage.cpuUsage)
        if (ResourceUsage._lastCpuSampleMs !== 19650)
            fail("backward wall-clock jump did not re-anchor _lastCpuSampleMs: " + ResourceUsage._lastCpuSampleMs)

        // 14. stop() resets previousCpuStats, marks snapshot stale, and preserves in-flight _statReloadPending
        ResourceUsage._statReloadPending = true
        ResourceUsage.stop()
        if (ResourceUsage.previousCpuStats !== null)
            fail("stop() did not reset previousCpuStats")
        if (!ResourceUsage._statNeedsFreshBaseline)
            fail("stop() did not set _statNeedsFreshBaseline")
        if (!ResourceUsage._statReloadPending)
            fail("stop() prematurely cleared in-flight _statReloadPending")
        ResourceUsage._statReloadPending = false

        console.log("PASS: ResourceUsage CPU spike guard verified")
        Qt.quit()
        } catch (err) {
            fail("uncaught exception: " + err)
        }
        }
    }
}
""",
                encoding="utf-8",
            )

            env = {
                k: v
                for k, v in os.environ.items()
                if k not in ("WAYLAND_DISPLAY", "DISPLAY")
            }
            env["QT_QPA_PLATFORM"] = "offscreen"
            env["QT_QUICK_BACKEND"] = "software"
            proc = subprocess.run(
                [qs_bin, "-p", str(shell_qml), "--no-color"],
                env=env,
                capture_output=True,
                text=True,
                timeout=20,
                check=False,
            )
            output = f"{proc.stdout}\n{proc.stderr}"
            self.assertEqual(proc.returncode, 0, f"qs failed (rc={proc.returncode}):\n{output}")
            self.assertIn("PASS: ResourceUsage CPU spike guard verified", output)

    def test_resource_usage_stop_resume_discards_stale_proc_stat_snapshot_runtime(self) -> None:
        qs_bin = shutil.which("qs")
        if not qs_bin:
            self.skipTest("qs binary not installed")

        with tempfile.TemporaryDirectory(prefix="alis-cpu-resume-guard-") as tmp:
            tmp_path = Path(tmp)
            common_dir = tmp_path / "modules" / "common"
            common_dir.mkdir(parents=True, exist_ok=True)
            (common_dir / "qmldir").write_text("singleton Config 1.0 Config.qml\n", encoding="utf-8")
            (common_dir / "Config.qml").write_text(
                "pragma Singleton\nimport QtQuick\nQtObject {\n"
                "    property var options: ({\n"
                "        resources: { updateInterval: 250, autoStopDelay: 15000, historyLength: 60, monitorGpu: false },\n"
                "        performance: { lowPower: false }\n"
                "    })\n"
                "}\n",
                encoding="utf-8",
            )
            services_dir = tmp_path / "services"
            services_dir.mkdir(parents=True, exist_ok=True)
            (services_dir / "qmldir").write_text("singleton ResourceUsage 1.0 ResourceUsage.qml\n", encoding="utf-8")
            (services_dir / "ResourceUsage.qml").symlink_to(REPO_ROOT / "services" / "ResourceUsage.qml")

            shell_qml = tmp_path / "shell.qml"
            shell_qml.write_text(
                """
import QtQuick
import Quickshell
import qs.services

Scope {
    id: root
    property int phase: 0
    property double preStopTotal: -1
    property double resumedBaselineTotal: -1

    function fail(msg) {
        console.error("FAIL:", msg)
        Qt.exit(2)
    }

    Timer {
        interval: 350
        running: true
        repeat: true
        onTriggered: {
            phase++
            if (phase === 1) {
                ResourceUsage.ensureRunning(false, false)
            } else if (phase === 2) {
                // 350ms after cold start (updateInterval=250): must have a baseline and valid [0,1] reading
                if (!ResourceUsage.previousCpuStats || ResourceUsage.previousCpuStats.total <= 0)
                    fail("cold start did not establish baseline on tick 1")
                if (!(ResourceUsage.cpuUsage >= 0 && ResourceUsage.cpuUsage <= 1))
                    fail("cpuUsage out of [0,1] range: " + ResourceUsage.cpuUsage)
                preStopTotal = ResourceUsage.previousCpuStats.total
                ResourceUsage.stop()
            } else if (phase === 3) {
                // Resumed 350ms after stop(): must NOT anchor previousCpuStats to stale preStopTotal
                ResourceUsage.ensureRunning(false, false)
                if (ResourceUsage.previousCpuStats !== null)
                    fail("resume synchronously anchored stale pre-stop snapshot: " + JSON.stringify(ResourceUsage.previousCpuStats))
            } else if (phase === 4) {
                if (!ResourceUsage.previousCpuStats)
                    fail("resume did not establish fresh baseline after reload")
                resumedBaselineTotal = ResourceUsage.previousCpuStats.total
                if (resumedBaselineTotal <= preStopTotal)
                    fail("resume reused stale pre-stop /proc/stat counter (" + resumedBaselineTotal + " <= " + preStopTotal + ")")
                if (!(ResourceUsage.cpuUsage >= 0 && ResourceUsage.cpuUsage <= 1))
                    fail("post-resume cpuUsage out of [0,1]: " + ResourceUsage.cpuUsage)
                console.log("PASS: ResourceUsage stop/resume fresh baseline verified")
                Qt.quit()
            }
        }
    }
}
""",
                encoding="utf-8",
            )

            env = {
                k: v
                for k, v in os.environ.items()
                if k not in ("WAYLAND_DISPLAY", "DISPLAY")
            }
            env["QT_QPA_PLATFORM"] = "offscreen"
            env["QT_QUICK_BACKEND"] = "software"
            proc = subprocess.run(
                [qs_bin, "-p", str(shell_qml), "--no-color"],
                env=env,
                capture_output=True,
                text=True,
                timeout=20,
                check=False,
            )
            output = f"{proc.stdout}\n{proc.stderr}"
            self.assertEqual(proc.returncode, 0, f"qs failed (rc={proc.returncode}):\n{output}")
            self.assertIn("PASS: ResourceUsage stop/resume fresh baseline verified", output)

    def test_background_media_and_wallfx_helpers_cap_cpu_threads(self) -> None:
        wallpapers = (REPO_ROOT / "services/Wallpapers.qml").read_text(encoding="utf-8")
        self.assertIn('nice -n 19 ffmpeg -y -threads 1 -i "$2" -threads 1 -vf "thumbnail=n=100"', wallpapers)
        self.assertIn('nice -n 19 ffmpeg -y -threads 1 -i " + quote(item.filePath)', wallpapers)

        thumbgen_py = (REPO_ROOT / "scripts/thumbnails/thumbgen.py").read_text(encoding="utf-8")
        self.assertIn('"-limit", "thread", "1"', thumbgen_py)
        self.assertIn('MAGICK_THREAD_LIMIT', thumbgen_py)

        magick_sh = (REPO_ROOT / "scripts/thumbnails/generate-thumbnails-magick.sh").read_text(encoding="utf-8")
        self.assertIn("-limit thread", magick_sh)
        self.assertIn("MAGICK_THREAD_LIMIT", magick_sh)

        wallfx = (REPO_ROOT / "scripts/wallfx/wallfx_helper.py").read_text(encoding="utf-8")
        self.assertIn("OMP_NUM_THREADS", wallfx)
        self.assertIn("OPENBLAS_NUM_THREADS", wallfx)
        self.assertIn("OPENCV_FOR_THREADS_NUM", wallfx)
        self.assertIn("cv2.setNumThreads", wallfx)

        img_conv = (REPO_ROOT / "modules/background/widgets/imageConverter/ImageConverterWidget.qml").read_text(encoding="utf-8")
        self.assertIn('"-threads", "2"', img_conv)

        corner_wrap = (REPO_ROOT / "modules/abyss/bar/AbyssCornerWrapContent.qml").read_text(encoding="utf-8")
        self.assertIn("const clampPct = v => Math.max(0, Math.min(100,", corner_wrap)

        preview_rs = (REPO_ROOT / "native/alis-theme/src/preview.rs").read_text(encoding="utf-8")
        self.assertIn('"-threads",\n                    "1",\n                    "-i"', preview_rs)
        self.assertIn('"MAGICK_THREAD_LIMIT", "1"', preview_rs)

        sddm_rs = (REPO_ROOT / "native/alis-theme/src/sddm.rs").read_text(encoding="utf-8")
        self.assertIn('"-y", "-threads", "1", "-i"', sddm_rs)

        switchwall = (REPO_ROOT / "scripts/colors/switchwall.sh").read_text(encoding="utf-8")
        self.assertIn('nice -n 19 ffmpeg -y -threads 1 -i "$media_path" -threads 1 -vf "thumbnail=n=100"', switchwall)
        self.assertIn('MAGICK_THREAD_LIMIT=1 magick -limit thread 1 "$media_path[0]"', switchwall)
        self.assertIn('MAGICK_THREAD_LIMIT=1 magick "${lum_source}[0]"', switchwall)

        preview_py = (REPO_ROOT / "scripts/colors/preview-palette.py").read_text(encoding="utf-8")
        self.assertIn('"-threads", "1", "-i", str(path), "-threads", "1"', preview_py)
        self.assertIn('"MAGICK_THREAD_LIMIT", "1"', preview_py)

        colortags_py = (REPO_ROOT / "scripts/colors/wallpaper-color-tags.py").read_text(encoding="utf-8")
        self.assertIn("max(1, min(4, (os.cpu_count() or 4) // 3))", colortags_py)

        anti_flash = (REPO_ROOT / "services/AntiFlashbangSampler.qml").read_text(encoding="utf-8")
        self.assertIn("MAGICK_THREAD_LIMIT=1 magick -limit thread 1", anti_flash)

        sddm_py = (REPO_ROOT / "scripts/sddm/sync-pixel-sddm.py").read_text(encoding="utf-8")
        self.assertIn('"-threads",\n                "1",\n                "-i"', sddm_py)

        skew_qml = (REPO_ROOT / "modules/wallpaperSelector/WallpaperSkewView.qml").read_text(encoding="utf-8")
        self.assertIn("MAGICK_THREAD_LIMIT=1 nice -n 19 convert -limit thread 1", skew_qml)

        region_qml = (REPO_ROOT / "modules/regionSelector/RegionSelection.qml").read_text(encoding="utf-8")
        self.assertEqual(region_qml.count("OMP_THREAD_LIMIT=2 /usr/bin/tesseract"), 2)

        for cv_rel in (
            "scripts/colors/scheme_for_image.py",
            "scripts/images/find_regions.py",
            "scripts/images/least_busy_region.py",
        ):
            cv_src = (REPO_ROOT / cv_rel).read_text(encoding="utf-8")
            self.assertIn("OPENCV_FOR_THREADS_NUM", cv_src, cv_rel)
            self.assertIn("cv2.setNumThreads", cv_src, cv_rel)

        portable_py = (REPO_ROOT / "scripts/apps/manage-portable-apps.py").read_text(encoding="utf-8")
        self.assertIn('f"-mmt={max(1, min(4, (os.cpu_count() or 4) // 3))}"', portable_py)
        self.assertIn("XZ_OPT", portable_py)
        self.assertIn("ZSTD_NBTHREADS", portable_py)


if __name__ == "__main__":
    unittest.main(verbosity=2)
