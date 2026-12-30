# Makes the four original songs the website's laptop plays.  python3 songs.py <folder>   (needs numpy, scipy, ffmpeg)
import numpy as np, sys, subprocess, os
from scipy.signal import butter, sosfilt, fftconvolve
from scipy.io import wavfile
SR = 44100; out = sys.argv[1]; rng = np.random.default_rng(7)
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
def lp(x, f, o=2): return sosfilt(butter(o, f, 'low', fs=SR, output='sos'), x)
def hp(x, f, o=2): return sosfilt(butter(o, f, 'high', fs=SR, output='sos'), x)
def T(d): return np.arange(int(d * SR)) / SR
def ep(m, d, v):                       # soft electric piano
    t = T(d + 1.4); f = hz(m)
    mod = np.sin(2*np.pi*f*t) * (1.5*v*np.exp(-t*3.2) + .12) + .25*v*np.sin(2*np.pi*14*f*t)*np.exp(-t*22)
    e = (1-np.exp(-t*260)) * np.exp(-t*(1.0 + m/90)) * np.where(t < d, 1, np.exp(-(t-d)*5))
    return np.sin(2*np.pi*f*t + mod) * e * v
def pluck(m, d, v):                    # nylon-like string
    t = T(d + 1.6); f = hz(m); x = 0
    for k in range(1, 9): x = x + np.sin(2*np.pi*f*k*t*(1+.0002*k*k)) * np.exp(-t*(1.3+.9*k)) / k**1.25 * abs(np.sin(np.pi*k*.21))
    return x * (1-np.exp(-t*700)) * v * 1.5
def bell(m, d, v):
    t = T(2.4); f = hz(m)
    return (np.sin(2*np.pi*f*t)*np.exp(-t*2.2) + .35*np.sin(2*np.pi*2.756*f*t)*np.exp(-t*5) + .12*np.sin(2*np.pi*5.4*f*t)*np.exp(-t*11)) * (1-np.exp(-t*500)) * v * .7
def pad(m, d, v):
    t = T(d + 1.2); f = hz(m); x = 0
    for c in (-.07, .0, .06): x = x + sum(np.sin(2*np.pi*hz(m+c)*k*t + k*c*40)/k**1.7 for k in range(1, 6))
    return x * np.minimum(1, t/.7) * np.where(t < d, 1, np.exp(-(t-d)*3.5)) * v * .22
def bass(m, d, v):
    t = T(d + .25); f = hz(m)
    return (np.sin(2*np.pi*f*t) + .28*np.sin(4*np.pi*f*t)*np.exp(-t*5)) * (1-np.exp(-t*140)) * np.exp(-t*.9) * np.where(t < d, 1, np.exp(-(t-d)*22)) * v
def kick(v): t = T(.42); return np.sin(2*np.pi*(46*t + 9*(1-np.exp(-t*30))/3)) * np.exp(-t*9.5) * (1-np.exp(-t*900)) * v
def rim(v): t = T(.22); n = rng.standard_normal(len(t)); return (lp(hp(n, 900), 5200)*np.exp(-t*30)*.55 + np.sin(2*np.pi*210*t)*np.exp(-t*32)*.5) * v
def hat(v, d=55): t = T(.12); return hp(rng.standard_normal(len(t)), 7500) * np.exp(-t*d) * v * .4
def verb(sec, tone):
    t = T(sec); return np.stack([lp(rng.standard_normal(len(t)), tone) * np.exp(-t*5/sec) * np.minimum(1, t/.012) for _ in 'LR'])
def song(name, bpm, chords, lead_voice, comp, lead, drums, swing=.0, wet=.3, tone=4200):
    b = 60 / bpm; bars = len(chords); L = int(round(bars * 4 * b * SR)); dry = np.zeros((2, L)); send = np.zeros((2, L)); duck = np.ones(L)
    def put(x, beat, pan=0., w=wet, human=.006):
        beat += swing if abs((beat * 2) % 2 - 1) < .01 else 0
        i = int((beat * b + rng.uniform(0, human)) * SR); ix = (i + np.arange(len(x))) % L     # wraps, so the loop has no seam
        for ch, g in ((0, np.cos((pan+1)*np.pi/4)), (1, np.sin((pan+1)*np.pi/4))): np.add.at(dry[ch], ix, x*g); np.add.at(send[ch], ix, x*g*w)
    for i, (root, notes) in enumerate(chords):
        s = i * 4
        for m in notes: put(pad(m, 4*b, .16), s, (m % 5 - 2) * .22, .5)
        put(bass(root, 1.4*b, .42), s, 0, 0); put(bass(root, .45*b, .28), s + 1.5, 0, 0); put(bass(root + (7 if i % 2 else 12), .9*b, .32), s + 2.5, 0, 0)
        comp(put, s, notes, b, i)
        if drums:
            for q in (0, 2.5): put(kick(.62), s + q, 0, .02, .002)
            for q in (1, 3): put(rim(.34), s + q, .08, .25, .004)
            for q in range(8): put(hat(.30 if q % 2 else .18, 38 if q == 5 else 60), s + q/2, .3, .08, .004)
    for beat, m, d, v in lead: put(lead_voice(m, d*b, v), beat, -.12, .45)
    ir = verb(2.2, tone); wetsig = np.stack([np.fft.irfft(np.fft.rfft(send[c]) * np.fft.rfft(ir[c], L), L) for c in (0, 1)])
    x = dry + wetsig * .030; x = np.stack([hp(np.tile(c, 2), 32)[L:] for c in x]); x = np.stack([lp(np.tile(c, 2), 9500)[L:] for c in x])
    x = np.tanh(x / np.sqrt(np.mean(x**2)) * .14 * 1.2) / 1.2
    x = np.concatenate([x[:, -int(.2*SR):], x, x[:, :int(.3*SR)]], 1)     # a little extra on both sides for the seamless loop
    p = f'{out}/{name}'; wavfile.write(p + '.wav', SR, (np.clip(x, -1, 1).T * 32767).astype(np.int16))
    subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', p + '.wav', '-codec:a', 'libmp3lame', '-b:a', '112k', p + '.mp3'], check=True)
    print(name, 'loop', round(L / SR, 4), 'peak', round(float(np.abs(x).max()), 2), os.path.getsize(p + '.mp3') // 1024, 'KB')
def strum(voice, v): return lambda put, s, n, b, i: [put(voice(m, 1.3*b, v), s + q + j*.03, (j-2)*.15) for q in (0, 1.5, 3) for j, m in enumerate(n)]
def arp(voice, v, steps): return lambda put, s, n, b, i: [put(voice(n[k % len(n)] + 12*(k // len(n)), .8*b, v*(1 if q % 2 == 0 else .75)), s + q/2, (k % 3 - 1)*.35) for q, k in enumerate(steps)]
song('1', 76, [(41, [60,64,67,69]), (40, [59,62,67,71]), (38, [60,65,69,72]), (43, [59,65,69,74]), (41, [60,64,67,69]), (40, [59,64,67,74]), (38, [60,65,69,72]), (36, [59,64,67,74])], ep, strum(ep, .13),
     [(0.5,76,1,.3),(1.5,79,.5,.28),(2,81,1.6,.32),(4.5,79,.5,.28),(5,76,.5,.26),(5.5,74,2,.3),(8.5,77,.5,.28),(9,76,.5,.26),(9.5,72,1.5,.3),(12,74,.5,.26),(12.5,76,.5,.28),(13,79,2.4,.3),(16.5,76,1,.3),(17.5,79,.5,.28),(18,84,1.6,.3),(20.5,83,.5,.27),(21,79,.5,.26),(21.5,76,2,.3),(24.5,77,.5,.28),(25,81,.5,.28),(25.5,79,1.5,.3),(28,76,.5,.26),(28.5,74,.5,.26),(29,71,.5,.24),(29.5,72,2,.3)], True, .06)
song('2', 92, [(43, [59,62,67,71]), (40, [59,64,67,71]), (36, [60,64,67,71]), (38, [57,62,66,72])]*2, pluck, arp(pluck, .30, [0,2,1,3,2,1,3,2]),
     [(0,79,1.5,.34),(1.5,78,.5,.28),(2,74,2,.32),(4,76,1,.32),(5,74,1,.3),(6,71,2,.32),(8,72,1,.3),(9,74,1,.3),(10,76,1.5,.32),(11.5,79,.5,.3),(12,78,3,.33),(16,83,1.5,.33),(17.5,81,.5,.28),(18,79,2,.32),(20,78,1,.3),(21,79,1,.3),(22,76,2,.32),(24,74,1,.3),(25,76,1,.3),(26,79,2,.32),(28,81,1.5,.32),(29.5,78,.5,.28),(30,79,2,.33)], False, 0, .34, 5200)
song('3', 68, [(45, [60,64,67,71]), (41, [60,64,69,72]), (36, [59,64,67,74]), (43, [59,62,69,74]), (45, [60,64,67,71]), (41, [57,64,67,72]), (38, [57,60,65,72]), (40, [59,62,68,71])], bell, arp(ep, .15, [0,1,2,3,4,3,2,1]),
     [(0,83,2,.2),(3,84,1,.18),(4,88,3,.2),(8,86,2,.2),(10.5,83,1,.18),(12,81,3,.2),(16,84,2,.2),(18.5,83,1,.18),(20,79,3,.2),(24,81,2,.2),(26.5,84,1,.18),(28,83,1.5,.2),(30,80,1.5,.18)], False, 0, .5, 3600)
song('4', 98, [(46, [57,62,65,69]), (45, [55,60,64,67]), (43, [58,62,65,69]), (36, [58,64,67,70]), (46, [57,62,65,69]), (45, [60,64,67,72]), (43, [58,62,65,70]), (41, [57,60,64,69])], ep, strum(pluck, .24),
     [(0,81,.5,.28),(.5,84,.5,.3),(1.5,81,.5,.27),(2,79,1,.3),(4.5,76,.5,.27),(5,79,.5,.28),(6,72,1.5,.3),(8,77,.5,.28),(8.5,79,.5,.28),(9.5,81,.5,.28),(10,82,1,.3),(12.5,79,.5,.28),(13,76,.5,.27),(14,74,1.5,.3),(16,81,.5,.28),(16.5,84,.5,.3),(17.5,86,.5,.3),(18,84,1,.3),(20.5,79,.5,.28),(21,81,.5,.28),(22,84,1.5,.3),(24,82,.5,.28),(24.5,81,.5,.28),(25.5,79,.5,.28),(26,77,1,.3),(28,76,.5,.27),(28.5,79,.5,.28),(29,77,2.5,.3)], True, .05)
