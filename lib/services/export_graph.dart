import 'dart:math' as math;

import '../models/catalog.dart';
import '../models/project.dart';

String _f(double v) => v.toStringAsFixed(3);

class ExportSettings {
  final int shortSide;
  final int fps;
  final int crf;
  const ExportSettings({this.shortSide = 1080, this.fps = 30, this.crf = 20});
}

/// A text layer already rendered to a PNG, positioned on the output frame.
class TextAsset {
  final TextLayer layer;
  final String pngPath;
  final double left, top;
  const TextAsset(this.layer, this.pngPath, this.left, this.top);
}

/// Video encoder choices, tried in order until one works on the device.
const encoderChains = <String, List<String>>{
  'libx264': ['-c:v', 'libx264', '-preset', 'veryfast', '-profile:v', 'high'],
  'h264_mediacodec': ['-c:v', 'h264_mediacodec'],
  'h264_videotoolbox': ['-c:v', 'h264_videotoolbox'],
  'mpeg4': ['-c:v', 'mpeg4', '-q:v', '3'],
};

/// Builds the complete FFmpeg command for a project. Pure Dart: no plugins,
/// no I/O, so it can be unit tested.
class ExportGraph {
  final Project project;
  final ExportSettings s;
  final int w, h;
  final double total;

  ExportGraph(this.project, this.s)
      : w = outputSize(project.ratio, s.shortSide).$1,
        h = outputSize(project.ratio, s.shortSide).$2,
        total = project.duration;

  List<String> build({
    required List<TextAsset> texts,
    required String output,
    String encoder = 'libx264',
  }) {
    final pr = project;
    if (pr.clips.isEmpty) throw StateError('Nothing to export');
    final fps = s.fps;
    final args = <String>['-y', '-hide_banner'];
    final g = <String>[];
    var input = 0;
    final starts = pr.clipStarts();
    final beats = pr.music?.timelineBeats(total) ?? const <double>[];

    // 1. One chain per clip, normalised to WxH @ fps, yuv420p, exact length.
    for (var i = 0; i < pr.clips.length; i++) {
      final c = pr.clips[i];
      final d = c.duration;
      if (c.isVideo) {
        args.addAll([
          '-ss', _f(c.trimStart), '-t', _f(c.trimEnd - c.trimStart), //
          '-i', c.path,
        ]);
      } else {
        args.addAll(['-loop', '1', '-framerate', '$fps', '-t', _f(d), '-i', c.path]);
      }
      final k = input++;
      final local = beats
          .map((b) => b - starts[i])
          .where((b) => b >= -0.5 && b <= d)
          .take(48)
          .toList();
      g.add(_videoChain(c, k, i, local));
      g.add(_audioChain(c, k, i));
    }

    // 2. Group runs of clips with no transition and concat them; join the
    //    groups with xfade / acrossfade.
    final groups = <(String, String, double, int)>[]; // v, a, length, lastIdx
    var gStart = 0;
    for (var i = 0; i < pr.clips.length; i++) {
      final ends = i == pr.clips.length - 1 || pr.transitionAfter(i) > 0;
      if (!ends) continue;
      final n = i - gStart + 1;
      var len = 0.0;
      for (var j = gStart; j <= i; j++) {
        len += pr.clips[j].duration;
      }
      if (n == 1) {
        groups.add(('v$gStart', 'a$gStart', len, i));
      } else {
        final gi = groups.length;
        final ins = [for (var j = gStart; j <= i; j++) '[v$j][a$j]'].join();
        g.add('${ins}concat=n=$n:v=1:a=1[gvr$gi][ga$gi]');
        g.add('[gvr$gi]settb=1/$tbDen[gv$gi]');
        groups.add(('gv$gi', 'ga$gi', len, i));
      }
      gStart = i + 1;
    }
    var v = groups.first.$1, a = groups.first.$2;
    var len = groups.first.$3;
    for (var gi = 1; gi < groups.length; gi++) {
      final prevLast = groups[gi - 1].$4;
      final td = pr.transitionAfter(prevLast);
      final type = pr.clips[prevLast].transition;
      g.add('[$v][${groups[gi].$1}]xfade=transition=$type:'
          'duration=${_f(td)}:offset=${_f(xfadeOffset(len - td, fps))}[xv$gi]');
      g.add('[$a][${groups[gi].$2}]acrossfade=d=${_f(td)}[xa$gi]');
      v = 'xv$gi';
      a = 'xa$gi';
      len += groups[gi].$3 - td;
    }

    // 3. Make the video exactly [total] long: holds the last frame if text
    //    runs past the final clip and absorbs xfade's frame rounding.
    g.add('[$v]tpad=stop_mode=clone:stop_duration=${_f(math.max(0, total - len) + 0.2)},'
        'trim=duration=${_f(total)}[vpad]');
    v = 'vpad';

    // 4. Text overlays (pre-rendered PNGs, animated with overlay expressions).
    for (var j = 0; j < texts.length; j++) {
      final t = texts[j];
      final l = t.layer;
      final st = l.start, en = math.min(l.end, total);
      if (en - st < 0.05) continue;
      args.addAll([
        '-itsoffset', _f(st), '-loop', '1', '-framerate', '$fps', //
        '-t', _f(en - st), '-i', t.pngPath,
      ]);
      final k = input++;
      final fadeLen = math.min(textAnimIn, (en - st) / 2);
      final fades = <String>['format=rgba'];
      if (l.animation == 'fade' || l.animation == 'rise') {
        fades.add('fade=t=in:st=${_f(st)}:d=${_f(fadeLen)}:alpha=1');
      }
      if (l.animation == 'fade' || l.animation == 'rise' || l.animation == 'slide') {
        fades.add('fade=t=out:st=${_f(en - fadeLen)}:d=${_f(fadeLen)}:alpha=1');
      }
      g.add('[$k:v]${fades.join(',')}[tx$j]');
      final p = 'max(0,1-(t-${_f(st)})/${_f(textAnimIn)})';
      var x = _f(t.left), y = _f(t.top);
      switch (l.animation) {
        case 'rise':
          y = '${_f(t.top)}+0.12*H*pow($p,2)';
        case 'slide':
          x = '${_f(t.left)}+0.4*W*pow($p,2)';
        case 'bounce':
          final m = 'mod((t-${_f(st)})*3,1)';
          y = '${_f(t.top)}-0.1*H*$m*(1-$m)';
      }
      g.add("[$v][tx$j]overlay=x='$x':y='$y':"
          "enable='between(t,${_f(st)},${_f(en)})':eof_action=pass[ov$j]");
      v = 'ov$j';
    }
    g.add('[$v]format=yuv420p[vout]');

    // 5. Audio: pad clip audio to full length, mix in music.
    final m = pr.music;
    final avail = m == null ? 0.0 : m.sourceDuration - m.trimStart;
    if (m != null && avail > 0.05 && m.start < total) {
      args.addAll([
        '-ss', _f(m.trimStart), //
        '-t', _f(math.min(avail, total - m.start) + 0.2),
        '-i', m.path,
      ]);
      final k = input++;
      final delay = (m.start * 1000).round();
      var chain = '[$k:a]asetpts=PTS-STARTPTS,aresample=44100,'
          'aformat=sample_fmts=fltp:channel_layouts=stereo,'
          'volume=${_f(m.volume)}';
      if (delay > 0) chain += ',adelay=$delay:all=1';
      chain += ',apad,atrim=0:${_f(total)}';
      if (m.fadeOut && total > 3) {
        chain += ',afade=t=out:st=${_f(total - 1.5)}:d=1.5';
      }
      g.add('$chain[mus]');
      g.add('[$a]apad,atrim=0:${_f(total)}[amain]');
      g.add('[amain][mus]amix=inputs=2:duration=first:'
          'dropout_transition=0:normalize=0[aout]');
    } else {
      g.add('[$a]apad,atrim=0:${_f(total)}[aout]');
    }

    args.addAll([
      '-filter_complex', g.join(';'),
      '-map', '[vout]', '-map', '[aout]',
      ...encoderChains[encoder]!,
      if (encoder == 'libx264') ...['-crf', '${s.crf}'],
      if (encoder == 'h264_mediacodec' || encoder == 'h264_videotoolbox')
        ...['-b:v', '${_bitrateKbps()}k'],
      '-pix_fmt', 'yuv420p', '-r', '$fps',
      '-c:a', 'aac', '-b:a', '192k', '-ar', '44100',
      '-movflags', '+faststart',
      output,
    ]);
    return args;
  }

  /// Timebase denominator for every video stream: 4 ticks per frame.
  int get tbDen => s.fps * 4;

  /// xfade rounds its offset to the stream timebase and, when the first
  /// transition frame lands exactly on it (progress == 1.0), the slideup
  /// transition reads one row past the frame buffer and crashes (seen with
  /// FFmpeg 8.0). With a 4-ticks-per-frame timebase and the offset snapped
  /// to half a frame, progress never reaches exactly 1.0. The result is never
  /// later than [nominal], so the first input is always long enough.
  static double xfadeOffset(double nominal, int fps) {
    if (nominal <= 0) return 0;
    final frames = (nominal * fps - 0.5).floorToDouble() + 0.5;
    return math.max(0, frames / fps);
  }

  int _bitrateKbps() {
    final px = w * h * s.fps;
    return (px * 0.12 / 1000).round().clamp(2000, 40000);
  }

  // -------------------------------------------------------------------------

  String _videoChain(MediaClip c, int k, int i, List<double> beats) {
    final fps = s.fps;
    final pre = c.isVideo
        ? 'setpts=(PTS-STARTPTS)/${_f(c.speed)}'
        : 'setpts=PTS-STARTPTS';
    final String base;
    if (project.background == 'blur') {
      int even(double v) => math.max(2, (v / 2).round() * 2);
      final sw = even(w / 10), sh = even(h / 10);
      base = '[$k:v]$pre,fps=$fps,split=2[bgs$i][fgs$i];'
          '[bgs$i]scale=$sw:$sh:force_original_aspect_ratio=increase,'
          'crop=$sw:$sh,gblur=sigma=3,scale=$w:$h,setsar=1[bg$i];'
          '[fgs$i]scale=$w:$h:force_original_aspect_ratio=decrease:'
          'force_divisible_by=2,setsar=1[fg$i];'
          '[bg$i][fg$i]overlay=(W-w)/2:(H-h)/2';
    } else {
      base = '[$k:v]$pre,fps=$fps,scale=$w:$h:force_original_aspect_ratio=decrease:'
          'force_divisible_by=2,pad=$w:$h:(ow-iw)/2:(oh-ih)/2:'
          'color=${backgroundFfmpegColor(project.background)},setsar=1';
    }
    final f = <String>[];
    final m = clipMatrix(c);
    if (!isIdentity(m)) f.add('format=rgba,colorchannelmixer=${_mixer(m)}');
    f.addAll(_motion(c, beats));
    f.addAll(_effect(c.effect, beats));
    f.addAll([
      'format=yuv420p',
      'tpad=stop_mode=clone:stop_duration=2',
      'trim=duration=${_f(c.duration)}',
      'setpts=PTS-STARTPTS',
      'settb=1/$tbDen',
    ]);
    return '$base,${f.join(',')}[v$i]';
  }

  String _audioChain(MediaClip c, int k, int i) {
    final d = _f(c.duration);
    const fmtOut = 'aformat=sample_fmts=fltp:channel_layouts=stereo';
    if (c.isVideo && c.hasAudio && c.volume > 0.001) {
      final tempo = atempoChain(c.speed);
      return '[$k:a]asetpts=PTS-STARTPTS${tempo.isEmpty ? '' : ',$tempo'},'
          'volume=${_f(c.volume)},aresample=44100,$fmtOut,'
          'apad,atrim=0:$d,asetpts=PTS-STARTPTS[a$i]';
    }
    return 'anullsrc=r=44100:cl=stereo,atrim=0:$d,$fmtOut,'
        'asetpts=PTS-STARTPTS[a$i]';
  }

  static String atempoChain(double speed) {
    if ((speed - 1).abs() < 1e-3) return '';
    final parts = <String>[];
    var r = speed;
    while (r > 2.0) {
      parts.add('atempo=2.0');
      r /= 2;
    }
    while (r < 0.5) {
      parts.add('atempo=0.5');
      r /= 0.5;
    }
    parts.add('atempo=${_f(r)}');
    return parts.join(',');
  }

  /// colorchannelmixer has no offset term, but with an opaque RGBA input the
  /// alpha column (ra/ga/ba) adds a constant, which is exactly the offset.
  static String _mixer(Matrix m) {
    double c(double v) => v.clamp(-2.0, 2.0);
    final names = ['r', 'g', 'b'];
    final parts = <String>[];
    for (var r = 0; r < 3; r++) {
      for (var col = 0; col < 3; col++) {
        parts.add('${names[r]}${names[col]}=${_f(c(m[r * 5 + col]))}');
      }
      parts.add('${names[r]}a=${_f(c(m[r * 5 + 4] / 255))}');
    }
    return parts.join(':');
  }

  List<String> _motion(MediaClip c, List<double> beats) {
    final fps = s.fps;
    final kfs = [...c.keyframes]..sort((a, b) => a.time.compareTo(b.time));
    final moves = kfs.any((k) => k.zoom != 1 || k.x != 0 || k.y != 0);
    final spins = kfs.any((k) => k.rotation != 0);
    final beatZoom = c.effect == 'beatzoom';
    final out = <String>[];
    if (moves || beatZoom) {
      final t = '(on/$fps)';
      var z = moves ? kfExpr(kfs, (k) => k.zoom, t) : '1';
      if (beatZoom) z = '($z)*(1+0.12*${pulseExpr(beats, t, 8)})';
      final px = moves ? kfExpr(kfs, (k) => k.x, t) : '0';
      final py = moves ? kfExpr(kfs, (k) => k.y, t) : '0';
      out.add("zoompan=z='max(1,$z)':x='(iw-iw/zoom)/2*(1+($px))':"
          "y='(ih-ih/zoom)/2*(1+($py))':d=1:s=${w}x$h:fps=$fps");
    }
    if (spins) {
      out.add("rotate=a='(${kfExpr(kfs, (k) => k.rotation, 't')})*PI/180':c=black");
    }
    return out;
  }

  List<String> _effect(String effect, List<double> beats) {
    final shift = math.max(2, (w * 0.008).round());
    switch (effect) {
      case 'shake':
        return [
          "crop=w=iw*0.9:h=ih*0.9:x='(iw-ow)/2*(1+sin(t*37))':"
              "y='(ih-oh)/2*(1+cos(t*29))'",
          'scale=$w:$h',
          'setsar=1',
        ];
      case 'flash':
        return ["hue=b='7*${pulseExpr(beats, 't', 10)}'"];
      case 'rgbsplit':
        return ['rgbashift=rh=-$shift:bh=$shift:edge=smear'];
      case 'glitch':
        return [
          'rgbashift=rh=-${shift * 2}:bh=${shift * 2}:gv=$shift:edge=smear',
          "crop=w=iw*0.94:h=ih*0.94:"
              "x='(iw-ow)/2*(1+gt(sin(t*11),0.7)*sin(t*97))':"
              "y='(ih-oh)/2*(1+gt(sin(t*7),0.8)*cos(t*53))'",
          'scale=$w:$h',
          'setsar=1',
        ];
      case 'motionblur':
        return ['tmix=frames=4'];
      case 'vignette':
        return ['vignette=angle=PI/4'];
      case 'retro':
        return [
          'noise=alls=16:allf=t',
          'rgbashift=rh=-$shift:bh=$shift:edge=smear',
          'eq=saturation=0.85:contrast=1.05',
        ];
    }
    return const [];
  }

  /// Piecewise smoothstep interpolation between keyframes, mirroring
  /// [motionAt] in the preview.
  static String kfExpr(
      List<Keyframe> kfs, double Function(Keyframe) get, String t) {
    if (kfs.isEmpty) return '0';
    if (kfs.length == 1) return _f(get(kfs.first));
    var expr = _f(get(kfs.last));
    for (var i = kfs.length - 2; i >= 0; i--) {
      final a = kfs[i], b = kfs[i + 1];
      final va = get(a), vb = get(b);
      final span = b.time - a.time;
      final String seg;
      if (span <= 1e-6) {
        seg = _f(vb);
      } else if ((va - vb).abs() < 1e-9) {
        seg = _f(va);
      } else {
        final p = 'clip(($t-${_f(a.time)})/${_f(span)},0,1)';
        seg = '(${_f(va)}+(${_f(vb - va)})*$p*$p*(3-2*$p))';
      }
      expr = 'if(lt($t,${_f(b.time)}),$seg,$expr)';
    }
    return expr;
  }

  /// exp(-decay * time since the latest beat), mirroring [beatPulse].
  static String pulseExpr(List<double> beats, String t, double decay) {
    if (beats.isEmpty) return 'exp(-mod($t,0.5)*${_f(decay)})';
    var since = '($t-${_f(beats.last)})';
    for (var i = beats.length - 1; i >= 1; i--) {
      since = 'if(lt($t,${_f(beats[i])}),($t-${_f(beats[i - 1])}),$since)';
    }
    since = 'if(lt($t,${_f(beats.first)}),99,$since)';
    return 'exp(-($since)*${_f(decay)})';
  }
}
