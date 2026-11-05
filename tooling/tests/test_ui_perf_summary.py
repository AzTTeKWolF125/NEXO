import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

MODULE = Path(__file__).resolve().parents[1] / 'summarize_ui_perf.py'
spec = importlib.util.spec_from_file_location('ui_perf_summary', MODULE)
summary = importlib.util.module_from_spec(spec)
spec.loader.exec_module(summary)

HEADER = 'Flags,IntendedVsync,Vsync,FrameCompleted,GpuCompleted,FrameDeadline,\n'


def dump(*rows):
    return 'Window: com.nexo.player.dev/MainActivity\n---PROFILEDATA---\n' + HEADER + ''.join(','.join(map(str, row)) + ',\n' for row in rows) + '---PROFILEDATA---\n'


class AndroidCaptureTests(unittest.TestCase):
    def test_current_process_cpu_delta_validates_pid_start_time_and_monotonic_counters(self):
        first = dict(available=True, pid='42', processStartTicks='123',
                     processTicks=100, totalCpuTicks=1000, hostElapsedMs=0, cpuCoreCount=4)
        second = {**first, 'processTicks': 200, 'totalCpuTicks': 1400, 'hostElapsedMs': 1000}
        result = summary.process_cpu([first, second], 100)
        self.assertEqual(result['cpuPercentOfOneCore']['mean'], 100)
        self.assertEqual(result['validIntervals'][0]['cpuWallCrossCheckPercentOfOneCore'], 100)
        for bad in [{**second, 'pid': '43'}, {**second, 'processStartTicks': '999'},
                    {**second, 'processTicks': 99}, {**second, 'totalCpuTicks': 1000},
                    {**second, 'hostElapsedMs': 0}]:
            self.assertFalse(summary.process_cpu([first, bad], 100)['available'])

    def test_realistic_ring_overlap_baseline_and_invalid_frames_are_not_double_counted(self):
        with tempfile.TemporaryDirectory(dir=MODULE.parents[1] / '.tmp') as temporary:
            folder = Path(temporary)
            manifest = {'status': 'complete', 'processStable': True, 'assumedDisplayHz': 60}
            (folder / 'manifest.json').write_text(json.dumps(manifest))
            baseline = (0, 900000000, 900000000, 910000000, 990000000, 916666667)
            slow = (0, 1000000000, 1000000000, 1022000000, 1099000000, 1016666667)
            ordinary = (0, 1100000000, 1100000000, 1108000000, 0, 0)
            (folder / 'baseline_gfxinfo.txt').write_text(dump(baseline))
            (folder / 'gfx_0001.txt').write_text(dump(baseline, slow, (1, 1050000000, 0, 1060000000, 0, 0)))
            (folder / 'gfx_0002.txt').write_text(dump(slow, ordinary, (0, 1200000000, 0, 9223372036854775807, 0, 0)))
            (folder / 'mem_0000.txt').write_text('TOTAL PSS: 100000 TOTAL RSS: 150000\n Graphics: 12345\n Native Heap: 12000\n')
            (folder / 'mem_final.txt').write_text('TOTAL PSS: 110000 TOTAL RSS: 160000\n Graphics: 0\n Native Heap: 12500\n')
            result = summary.summarize(folder)
            native = result['nativeViewTiming']
            self.assertEqual(native['baselineRowsExcluded'], 1)
            self.assertEqual(native['uniqueNewSampledFrames'], 2)
            self.assertEqual(native['nativeDeadlineMissCount'], 1)
            self.assertEqual(native['frameCompletionDurationMs']['max'], 22)
            self.assertEqual(result['memoryLastMinusFirstKb']['totalPssKb'], 10000)
            self.assertEqual(result['memoryLastMinusFirstKb']['graphicsPssKb'], -12345)
            self.assertFalse(native['isGpuJankMeasurement'])
            self.assertFalse(result['flutterFrameTiming']['available'])

    def test_no_hwui_rows_or_missing_graphics_is_unknown_not_zero(self):
        self.assertEqual(summary.frames('No window profile data available.'), [])
        parsed = summary.memory('TOTAL PSS: 125000 TOTAL RSS: 160000')
        self.assertIsNone(parsed['graphicsPssKb'])
        self.assertEqual(parsed['totalPssKb'], 125000)
        self.assertIsNone(summary.numbers([]))

    def test_old_and_new_framestats_columns_are_parsed_by_name(self):
        text = ('Window: native\nFlags,IntendedVsync,FrameCompleted,\n0,1000000,11000000,\n'
                'Flags,FrameCompleted,IntendedVsync,GpuCompleted,FrameDeadline,\n0,21000000,2000000,99000000,18666667,\n')
        rows = summary.frames(text)
        self.assertEqual([row['durationMs'] for row in rows], [10, 19])
        self.assertIsNone(rows[0]['missedNativeDeadline'])
        self.assertTrue(rows[1]['missedNativeDeadline'])

    def test_compare_rejects_different_device_or_incomplete_run(self):
        common = {'deviceSerialHash': 'same', 'model': 'TV', 'status': 'complete', 'processStable': True}
        a = {'manifest': {**common, 'versionCode': 2063}, 'memoryKb': {}}
        b = {'manifest': {**common, 'versionCode': 2064}, 'memoryKb': {}}
        self.assertTrue(summary.compare(a, b)['metadataComparable'])
        b['manifest']['deviceSerialHash'] = 'other'
        self.assertFalse(summary.compare(a, b)['metadataComparable'])
        b['manifest'] = {**common, 'status': 'failed'}
        self.assertFalse(summary.compare(a, b)['metadataComparable'])
        self.assertFalse(summary.compare(a, b)['flutterJankComparisonAvailable'])

    def test_cached_cpu_window_from_real_baseline_is_not_reported_as_current_cpu(self):
        with tempfile.TemporaryDirectory(dir=MODULE.parents[1] / '.tmp') as temporary:
            folder = Path(temporary)
            (folder / 'manifest.json').write_text(json.dumps({
                'status': 'complete', 'processStable': True, 'durationActualMs': 30776,
                'package': 'com.nexo.player.dev',
            }))
            (folder / 'baseline_gfxinfo.txt').write_text('No native View frames.')
            (folder / 'cpu_final.txt').write_text(
                'CPU usage from 311420ms to 123712ms ago (older window):\n'
                '  0.8% 9230/com.nexo.player.dev: 0.7% user +0% kernel\n')
            result = summary.summarize(folder)
            self.assertIsNone(result['appCpuPercentReportedByAndroid'])
            self.assertEqual(result['cpuWindowObservations'][0]['reportedPercent'], 0.8)
            self.assertFalse(result['cpuWindowObservations'][0]['freshWindowContainedByCaptureLength'])
            self.assertIsNone(result['nativeViewTiming']['nativeDeadlineMissCount'])


if __name__ == '__main__':
    unittest.main()
