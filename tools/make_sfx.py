#!/usr/bin/env python3
"""生成占位音效（PR9）：用正弦波、扫频和白噪声合成 13 个很短的 WAV，写到 assets/sfx/。

参考资料里没有任何音效文件，先用这些合成音顶替。以后换正式素材时保持文件名不变就行：
scripts/core/audio.gd 只按名字找 assets/sfx/<名字>.wav。

只用 Python 标准库。在工程根目录运行：
    python -I tools/make_sfx.py
生成之后要导入一次贴图 / 音效才能加载：
    godot --headless --path . --import --quit
重复运行会覆盖旧文件，内容一样（噪声的随机种子是固定的）。
"""

import math
import pathlib
import random
import struct
import wave

RATE = 22050
OUT = pathlib.Path(__file__).resolve().parent.parent / "assets" / "sfx"
TWO_PI = 2.0 * math.pi


def envelope(t, total, attack=0.004, release=0.03):
    """开头几毫秒淡入、结尾几毫秒淡出，去掉咔哒声。"""
    if t < attack:
        return t / attack
    if t > total - release:
        return max(0.0, (total - t) / release)
    return 1.0


def tone(start_hz, seconds, end_hz=None, volume=0.5, decay=5.0, vibrato=0.0):
    """一个音。end_hz 给了就从 start_hz 滑到 end_hz；decay 越大消得越快。"""
    end_hz = start_hz if end_hz is None else end_hz
    samples = []
    phase = 0.0
    for i in range(int(RATE * seconds)):
        t = i / RATE
        k = t / seconds
        freq = start_hz + (end_hz - start_hz) * k
        if vibrato:
            freq *= 1.0 + vibrato * math.sin(TWO_PI * 18.0 * t)
        phase += TWO_PI * freq / RATE
        samples.append(volume * math.exp(-decay * k) * envelope(t, seconds) * math.sin(phase))
    return samples


def noise(seconds, volume=0.4, decay=10.0, lowpass=0.2):
    """一阵噪声。lowpass 越小越闷（简单的一阶低通）。"""
    rng = random.Random(20261129)
    samples = []
    state = 0.0
    for i in range(int(RATE * seconds)):
        t = i / RATE
        state += lowpass * (rng.uniform(-1.0, 1.0) - state)
        samples.append(volume * math.exp(-decay * t / seconds) * envelope(t, seconds) * state)
    return samples


def mix(*layers):
    """几个声部叠在一起（取最长的长度）。"""
    length = max(len(layer) for layer in layers)
    return [sum(layer[i] for layer in layers if i < len(layer)) for i in range(length)]


def sequence(*parts, gap=0.02):
    """几个声部先后播放，中间留一点空。"""
    silence = [0.0] * int(RATE * gap)
    out = []
    for index, part in enumerate(parts):
        if index:
            out.extend(silence)
        out.extend(part)
    return out


def save(name, samples):
    peak = max(1e-6, max(abs(s) for s in samples))
    # 统一归一到 0.6 的峰值，免得有的响有的轻
    scale = 0.6 / peak
    data = b"".join(struct.pack("<h", int(max(-1.0, min(1.0, s * scale)) * 32767)) for s in samples)
    OUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT / (name + ".wav")), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(data)
    return len(samples)


def main():
    sounds = {
        # 点按钮
        "click": tone(1200.0, 0.05, 900.0, decay=12.0),
        # 一条提示（队友回应、学会技能、清掉营地……）
        "alert": sequence(tone(880.0, 0.07, decay=6.0), tone(1320.0, 0.10, decay=6.0), gap=0.0),
        # 给队友发了信号
        "signal": tone(500.0, 0.16, 1100.0, decay=4.0),
        # 英雄打中一下
        "hit": mix(noise(0.07, 0.5, 14.0, 0.3), tone(180.0, 0.08, 120.0, 0.5, 10.0)),
        # 施法
        "cast": tone(400.0, 0.22, 1600.0, decay=3.0, vibrato=0.03),
        # 升级
        "level_up": sequence(tone(660.0, 0.09, decay=3.0), tone(880.0, 0.09, decay=3.0), tone(1320.0, 0.16, decay=3.0), gap=0.0),
        # 英雄倒下
        "hero_down": tone(420.0, 0.5, 140.0, decay=2.5),
        # 英雄复活
        "hero_up": tone(300.0, 0.3, 900.0, decay=2.5),
        # 清掉营地
        "camp": mix(tone(523.0, 0.3, decay=3.0), tone(659.0, 0.3, decay=3.0), tone(784.0, 0.3, decay=3.0)),
        # 胜利、失败
        "victory": sequence(tone(523.0, 0.16, decay=2.0), tone(659.0, 0.16, decay=2.0), tone(784.0, 0.16, decay=2.0), tone(1047.0, 0.36, decay=2.0)),
        "defeat": sequence(tone(392.0, 0.2, decay=2.0), tone(349.0, 0.2, decay=2.0), tone(311.0, 0.2, decay=2.0), tone(262.0, 0.4, decay=2.0)),
        # 开局
        "level_start": sequence(tone(392.0, 0.12, decay=3.0), tone(523.0, 0.2, decay=3.0), gap=0.0),
    }
    for name, samples in sounds.items():
        save(name, samples)
    print("OK generated %d sfx -> %s" % (len(sounds), OUT))


if __name__ == "__main__":
    main()
