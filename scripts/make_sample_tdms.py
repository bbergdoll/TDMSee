#!/usr/bin/env python3
"""Generate the sample file that ships inside TDMSee ("Open Sample File").

    python3 scripts/make_sample_tdms.py

Writes src/SampleData/TDMSee Sample.tdms. Unlike make_test_tdms.py, which builds an
edge-case file for checking the reader, this one is meant to look like a real
measurement: a motor run-up with speed, vibration, current and temperature, plus a
slower environment log, a brake recording that starts partway through, and the times of
the run's events. It stays small (well under 1 MB) because it is bundled into
the app. The output is deterministic, so rerunning it gives an identical file.
"""
import datetime
import math
import os
import random

from make_test_tdms import F64, NO_RAW_DATA, TOC_META, TOC_NEW_OBJ_LIST, TOC_RAW, TS, Writer, path, prop, segment

START = datetime.datetime(2026, 3, 14, 9, 30, 0, tzinfo=datetime.timezone.utc)
OUT = os.path.join(os.path.dirname(__file__), '..', 'src', 'SampleData', 'TDMSee Sample.tdms')


def build():
    rng = random.Random(42)
    w = Writer('<')
    objs, raw = [], b''

    def add_channel(group, name, vals, rate, unit, description, start=START):
        nonlocal raw
        objs.append((path(group, name), w.raw_index(F64, len(vals)), [
            prop('unit_string', unit),
            prop('description', description),
            prop('wf_start_time', start),
            prop('wf_increment', 1 / rate),
            prop('wf_start_offset', 0.0),
            prop('wf_samples', len(vals)),
        ]))
        raw += w.values(F64, vals)

    objs.append((path(), NO_RAW_DATA, [
        prop('name', 'TDMSee Sample'),
        prop('author', 'TDMSee'),
        prop('description', 'Simulated motor run-up: speed ramps from idle to 3000 rpm and back.'),
        prop('datetime', START),
    ]))

    # Motor run-up, 1 kHz for 12 s: idle, ramp up, hold, ramp down.
    g = 'Motor Run-Up'
    objs.append((path(g), NO_RAW_DATA, [
        prop('description', 'Drive-end measurements sampled at 1 kHz.'),
        prop('Motor', 'M-200 test motor'),
        prop('Sample Rate (Hz)', 1000.0),
    ]))
    rate, n = 1000.0, 12_000

    def rpm_at(t):
        if t < 1: return 600.0
        if t < 5: return 600.0 + 2400.0 * (t - 1) / 4
        if t < 9: return 3000.0
        if t < 11: return 3000.0 - 2400.0 * (t - 9) / 2
        return 600.0

    speed, vib_x, vib_y, current, temp = [], [], [], [], []
    phase = 0.0
    for i in range(n):
        t = i / rate
        rpm = rpm_at(t)
        phase += 2 * math.pi * (rpm / 60) / rate
        amp = 0.05 + 0.6 * (rpm / 3000) ** 2
        speed.append(rpm + rng.gauss(0, 3))
        vib_x.append(amp * math.sin(phase) + 0.15 * amp * math.sin(2 * phase) + rng.gauss(0, 0.02))
        vib_y.append(amp * math.cos(phase + 0.3) + rng.gauss(0, 0.02))
        accel = rpm_at(t + 0.001) - rpm
        current.append(4.0 + 6.0 * rpm / 3000 + 400 * max(accel, 0) + rng.gauss(0, 0.08))
        temp.append(24.0 + 14.0 * (1 - math.exp(-t / 6)) + rng.gauss(0, 0.05))

    add_channel(g, 'Speed', speed, rate, 'rpm', 'Shaft speed from the encoder.')
    add_channel(g, 'Vibration X', vib_x, rate, 'g', 'Accelerometer, horizontal axis.')
    add_channel(g, 'Vibration Y', vib_y, rate, 'g', 'Accelerometer, vertical axis.')
    add_channel(g, 'Current', current, rate, 'A', 'Phase A motor current (RMS).')
    add_channel(g, 'Winding Temperature', temp, rate, '°C', 'Stator winding thermocouple.')

    # Environment, 10 Hz for the same 12 s.
    g = 'Environment'
    objs.append((path(g), NO_RAW_DATA, [prop('description', 'Test cell conditions sampled at 10 Hz.')]))
    rate, n = 10.0, 120
    add_channel(g, 'Ambient Temperature', [22.0 + 0.3 * math.sin(i / 25) + rng.gauss(0, 0.03) for i in range(n)],
                rate, '°C', 'Air temperature in the test cell.')
    add_channel(g, 'Relative Humidity', [41.0 - 0.02 * i + rng.gauss(0, 0.1) for i in range(n)],
                rate, '%', 'Relative humidity in the test cell.')

    # Brake, 500 Hz for the last 3 s: triggered when the ramp down begins, so it only
    # lines up with the speed if its own start time is used.
    g = 'Brake'
    objs.append((path(g), NO_RAW_DATA, [
        prop('description', 'Recording triggered when braking begins, 9 s into the run.'),
    ]))
    rate, n, delay = 500.0, 1_500, 9.0

    def pressure_at(t):  # t from the start of braking, which lasts 2 s
        applied = 600.0 * (1 - math.exp(-t / 0.15))
        return applied if t < 2 else 600.0 * math.exp(-(t - 2) / 0.1)

    add_channel(g, 'Brake Pressure', [pressure_at(i / rate) + rng.gauss(0, 4) for i in range(n)],
                rate, 'kPa', 'Brake line pressure.', start=START + datetime.timedelta(seconds=delay))

    # When each stage of the run began, as timestamps.
    g = 'Events'
    events = [START + datetime.timedelta(seconds=t) for t in (0, 1, 5, 9, 11, 12)]
    objs.append((path(g), NO_RAW_DATA, [prop('description', 'Times at which the run changed stage.')]))
    objs.append((path(g, 'Event Time'), w.raw_index(TS, len(events)), [
        prop('description', 'Start, ramp up, full speed, braking, idle, end.'),
    ]))
    raw += w.values(TS, events)

    return segment('<', TOC_META | TOC_NEW_OBJ_LIST | TOC_RAW, objs, raw)


if __name__ == '__main__':
    data = build()
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, 'wb') as f:
        f.write(data)
    print(f'wrote {os.path.normpath(OUT)}: {len(data):,} bytes')
