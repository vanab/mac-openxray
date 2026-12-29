"""Regression tests for the isolated Clear Sky renderer benchmark."""
import copy
import csv
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Flights'))
import benchmark
import engine
import recheck
import report
import show
import telemetry as t


class PublishedResults(unittest.TestCase):
    def test_trilogy_panoramas(self):
        path = Path(__file__).resolve().parents[1] / 'docs' / 'm2-max.csv'
        with path.open(encoding='utf-8') as stream:
            rows = list(csv.DictReader(stream))
        modes = ('metal', 'metal-no-tess', 'opengl')
        expected = [(game, mode) for game in ('soc', 'cs', 'cop') for mode in modes]
        self.assertCountEqual([(row['game'], row['mode']) for row in rows], expected)
        for row in rows:
            with self.subTest(game=row['game'], mode=row['mode']):
                self.assertEqual((row['width'], row['height']), ('3840', '2160'))
                elapsed = float(row['elapsed_ms'])
                self.assertAlmostEqual(elapsed, 12000, delta=500)
                frames = int(row['frames'])
                self.assertGreater(frames, 0)
                self.assertEqual(row['avg_fps'], f'{1000 * frames / elapsed:.1f}')


class FlightTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.maps = benchmark.catalog()

    def setUp(self):
        self.shot = benchmark.build_plan(self.maps, ['marsh'], ['dawn'], ['A'], 2, 1)['marsh'][0]
        self.frames = []
        for i in range(120):
            pos = t.at(self.shot['rail'], i / 120)
            row = dict.fromkeys(t.COLUMNS, 0)
            row.update(progress=i / 120, frame=1000 / 60, clock_ms=(i + 1) * 1000 / 60,
                       polys=9000, static_verts=150, sector=0, rays=1, shafts=.3,
                       x=pos[0], y=pos[1], z=pos[2])
            self.frames.append(row)

    def test_campaign(self):
        self.assertEqual(set(self.maps), {
            'marsh', 'escape', 'agroprom', 'agroprom_underground', 'garbage', 'darkvalley',
            'yantar', 'red_forest', 'military', 'limansk', 'hospital', 'stancia_2'})
        self.assertEqual(sum(m['probes'] for m in self.maps.values()), 180)
        self.assertTrue(all(len(set(s['candidate'] for s in m['routes'])) == 3 for m in self.maps.values()))
        self.assertNotIn('mp', engine.ARCHIVES)
        with self.assertRaises(ValueError):
            benchmark.parse_list('mp_pool', self.maps)

    def test_weather_coverage(self):
        plan = benchmark.build_plan(self.maps, self.maps, t.WEATHER, 'ABC', 10, 2.5)
        self.assertEqual(sum(map(len, plan.values())), 330)
        for lv, shots in plan.items():
            self.assertEqual(len(shots), 30 if lv in ('stancia_2','agroprom_underground') else 27)
            self.assertEqual(shots[0]['warmup'], 4)
            for letter in 'ABC':
                self.assertEqual(len({str(s['rail']) for s in shots if s['route'] == letter}), 1)
            self.assertEqual(len(engine.plan_text(lv, shots, True).splitlines()), len(shots)+1)
        self.assertEqual(benchmark.parse_list('day,day,dawn', t.WEATHER), ['day','dawn'])
        with self.assertRaises(ValueError):
            benchmark.build_plan(self.maps, ['marsh'], ['plant'], 'ABC', 10, 2)

    def test_launch_is_hidden_and_local(self):
        args = engine.command('engine', 'marsh', {'distance':'far','uncapped':False})
        required = {'-mac_bench','-mac_flight','-mac_extreme','-mac_far','-mac_grass','-nosplash',
                    '-nointro','-no_gamepad','-i','-silent_error_mode','-mac_shafts'}
        self.assertLessEqual(required, set(args))
        self.assertEqual(args[-1], 'server(marsh/single) client(localhost)')
        self.assertNotIn('-mac_uncapped',args)
        self.assertNotIn('-auto_load_arch',args)
        with self.assertRaises(ValueError):
            engine.command('engine', 'marsh -bad', {})

    def test_uncapped_defaults_and_explicit_playback(self):
        parser = benchmark.args_parser()
        self.assertTrue(parser.parse_args([]).uncapped)
        self.assertFalse(parser.parse_args(["--cap60"]).uncapped)
        self.assertTrue(parser.parse_args(["--uncapped"]).uncapped)
        opts = {"distance": "far", "uncapped": True}
        args = engine.command("engine", "escape", opts)
        self.assertIn("-mac_uncapped", args)
        self.assertIn("-mac_bench", args)
        self.assertNotIn("-mac_showflight", args)
        visible = show.playback_command("engine", "escape", True)
        self.assertIn("-mac_uncapped", visible)
        self.assertEqual(set(visible) - set(args), {"-mac_showflight", "-mac_counter"})
        self.assertEqual(set(args) - set(visible), {"-mac_bench", "-mac_nocounter"})
        levels = show.DEFAULT_MAPS.split(",")
        plan = show.playlist(self.maps, levels, 12)
        self.assertEqual(list(plan), ["escape", "red_forest", "agroprom"])
        self.assertEqual(len(plan["escape"]), 3)
        self.assertEqual(plan["red_forest"][1]["weather"], "rain")
        with self.assertRaises(ValueError):
            show.playlist(self.maps, levels, 12, "inside")

    def test_private_workspace(self):
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp).resolve()
            game, runtime, cwd = base/'game', base/'runtime', base/'cwd'
            for name in (*engine.ARCHIVES, 'mp', '_appdata_', 'gamedata'):
                (game/name).mkdir(parents=True)
            (game/'_appdata_/user.ltx').write_text('original')
            (runtime/'Resources/cs/gamedata').mkdir(parents=True)
            (runtime/'Resources/fsgame.ltx').write_text('test')
            cwd.mkdir()
            engine.workspace(cwd, game, runtime, 'isolated')
            self.assertEqual((cwd/'levels').resolve(), game/'levels')
            self.assertFalse((cwd/'mp').exists())
            self.assertEqual((cwd/'gamedata').resolve(), runtime/'Resources/cs/gamedata')
            self.assertEqual((game/'_appdata_/user.ltx').read_text(), 'original')
            self.assertFalse((cwd/'_appdata_').is_symlink())
            self.assertIn('snd_volume_music 0',(cwd/'_appdata_/user.ltx').read_text())

    def test_sampling(self):
        t.validate(self.frames, self.shot)
        a = t.stats(self.frames)
        self.assertEqual((a['fps'],a['low1'],a['target']), (60,60,True))
        self.assertEqual(len(t.trace(self.frames)),40)
        self.frames[-1]['frame'] = 100
        a = t.stats(self.frames)
        self.assertEqual(a['p99'],16.667)
        self.assertEqual(a['max'],100)
        self.assertEqual(a['slow'],1)
        self.assertAlmostEqual(a['fps'],1000*120/(119*1000/60+100),places=3)
        self.assertAlmostEqual(a['low1'],2000/(100+1000/60),places=3)
        self.assertFalse(a['target'])
        self.assertIsNone(a['cpu'])

    def test_rejects_missing_world_and_desync(self):
        for key,val in [('sector',4294967295),('static_verts',0),('progress',.1),('x',10000),
                        ('rain',.5),('shafts',0),('wfx',1)]:
            with self.subTest(key=key):
                bad = copy.deepcopy(self.frames)
                bad[57][key] = val
                with self.assertRaises(ValueError):
                    t.validate(bad,self.shot)
        with self.assertRaises(ValueError):
            t.validate([dict(r,rays=0) for r in self.frames],self.shot)
        with self.assertRaises(ValueError):
            t.validate(self.frames[:75],self.shot)

    def test_cpu_alignment(self):
        samples = [{'clock_ms':time,'cpu':busy,'game_cpu':100} for time,busy in
                   [(100,1),(1000,70),(2000,96),(3000,1)]]
        a = t.stats(self.frames,t.load_during(self.frames,samples))
        self.assertEqual((a['cpu'],a['cpu_n'],a['cpu_busy_pct']), (83,2,50))

    def test_repeat_selection_is_independent_of_fps(self):
        baseline = dict(cpu_n=10, seconds=10, cpu=74.9, cpu_busy_pct=24.9, fps=8)
        self.assertFalse(t.cpu_flag(baseline))
        self.assertEqual(t.cpu_flag(dict(baseline, cpu=75, fps=194)), "high_cpu")
        self.assertEqual(t.cpu_flag(dict(baseline, cpu_busy_pct=25)), "saturation")
        self.assertEqual(t.cpu_flag(dict(baseline, cpu_n=7)), "short_sample")
        self.assertEqual(t.cpu_flag(dict(baseline, cpu=None)), "short_sample")
        plan = benchmark.build_plan(self.maps, ["marsh"], ["rain"], "ABC", 10, 2.5)["marsh"]
        runs = [dict(s, index=i, stats=dict(baseline, cpu=90 if i else 18)) for i, s in enumerate(plan)]
        retries = t.retry_plan({"shots": runs}, plan)
        self.assertEqual([(s["route"], s["warmup"]) for _, s in retries], [("B", 4), ("C", 2.5)])
        self.assertEqual(plan[1]["warmup"], 2.5)
        runs[-1]["route"] = "D"
        with self.assertRaises(ValueError):
            t.retry_plan({"shots": runs}, plan)

    def test_verified_report_and_resume(self):
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp)/'report'
            plan = {'marsh':[self.shot]}
            manifest = dict(format=1, profile={'previews':False}, identity={}, host={}, plan=plan,
                            maps=[self.maps['marsh']], conditions=[t.WEATHER['dawn']])
            benchmark.initialize(out, manifest, False)
            benchmark.initialize(out, manifest, True)
            with self.assertRaises(ValueError):
                benchmark.initialize(out, manifest, False)
            with self.assertRaises(ValueError):
                benchmark.initialize(out, dict(manifest,format=2), True)
            run = out/'runs/marsh'
            run.mkdir()
            (run/'flight.txt').write_text(engine.plan_text('marsh',[self.shot],False))
            (run/'engine.log').write_text('hidden 1, focus 0, grabbed 0\n')
            (run/'load.csv').write_text('clock_ms,cpu,game_cpu\n')
            with (run/'frames.csv').open('w',newline='') as stream:
                writer=csv.DictWriter(stream,fieldnames=t.COLUMNS)
                writer.writeheader()
                writer.writerows(self.frames)
            result=t.trial(run,[self.shot],False)
            result.update(level='marsh',origin=1.)
            benchmark.safe_json(run/'result.json',result)
            report.generate(out,verify=True,quiet=True)
            self.assertIn('Пролёты по Зоне',(out/'index.html').read_text(encoding='utf8'))
            self.assertEqual(json.loads((out/'metrics.json').read_text())['summary']['frames'],120)
            self.assertEqual(len((out/'routes.csv').read_text().splitlines()),2)
            self.assertFalse((out/'repeat.csv').exists())
            self.assertEqual(len(recheck.pending(out, manifest)['marsh']), 1)
            second = out/'repeat/marsh'
            shutil.copytree(run, second)
            (second/'load.csv').write_text('clock_ms,cpu,game_cpu\n500,30,100\n1500,32,100\n')
            verified = t.trial(second, [self.shot], False)
            benchmark.safe_json(second/'result.json', dict(verified, level='marsh', origin=10000.))
            report.generate(out,verify=True,quiet=True)
            data = json.loads((out/'metrics.json').read_text())
            self.assertEqual(data['summary']['frames'],120)
            self.assertEqual(len(data['rechecks']),1)
            self.assertFalse(data['diagnostics'])
            self.assertEqual(data['maps'][0]['shots'][0]['stages']['render_over20'],0)
            self.assertEqual(data['maps'][0]['shots'][0]['stages']['update_p99'],0)
            self.assertEqual(data['maps'][0]['shots'][0]['peak']['progress'],0)
            pair = data['rechecks'][0]
            self.assertEqual((pair['reason'], pair['repeat_note']),('short_sample',''))
            self.assertEqual((pair['before_cpu'], pair['repeat_cpu']),(None,31))
            self.assertEqual((pair['before_fps'], pair['repeat_fps']),(60,60))
            self.assertEqual(len((out/'repeat.csv').read_text().splitlines()),2)
            (second/'flight.txt').write_text('different plan\n')
            with self.assertRaises(ValueError):
                report.generate(out, verify=True, quiet=True)
            shutil.rmtree(second)
            with (run/'frames.csv').open('a') as f:
                f.write((run/'frames.csv').read_text().splitlines()[-1]+'\n')
            with self.assertRaises(ValueError):
                report.generate(out,verify=True,quiet=True)


if __name__ == '__main__':
    unittest.main()
