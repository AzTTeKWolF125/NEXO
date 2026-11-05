/* Diagnostic only, never bundled. Reports numeric MP4 timeline/sample facts;
 * does not export media payload, URLs, text boxes or account information. ES5. */
(function (root, factory) {
  'use strict';
  if (typeof module === 'object' && module.exports) { module.exports = factory(); }
  else { root.NexoMP4Facts = factory(); }
}(this, function () {
  'use strict';
  function inspect(input) {
    var data, report = { bytes: 0, tracks: [], fragments: [], errors: [] }, visited = 0;
    try { data = input instanceof Uint8Array ? input : new Uint8Array(input); }
    catch (ignore) { report.errors.push('invalid_input'); return report; }
    report.bytes = data.byteLength;
    if (data.byteLength > 16777216) { report.errors.push('input_limit'); return report; }
    function u32(at) { return data[at] * 16777216 + data[at + 1] * 65536 + data[at + 2] * 256 + data[at + 3]; }
    function i32(at) { var value = u32(at); return value > 2147483647 ? value - 4294967296 : value; }
    function uint64(at) { var value = u32(at) * 4294967296 + u32(at + 4); return value <= 9007199254740991 ? value : null; }
    function type(at) { return String.fromCharCode(data[at], data[at + 1], data[at + 2], data[at + 3]); }
    function error(value) { if (report.errors.indexOf(value) < 0) { report.errors.push(value); } }
    function sps(start, end) {
      // H.264 7.3.2.1: stop after the frame/field coding flags. No pixels or raw
      // parameter-set bytes leave this function. frame_mbs_only=0 permits field
      // coding; it does not prove every decoded picture is interlaced.
      if (end - start < 5 || end - start > 4096) { return; }
      var bytes = [], at, bit = 0, zeroRun = 0;
      for (at = start + 1; at < end; at += 1) {
        if (zeroRun >= 2 && data[at] === 3) { zeroRun = 0; continue; }
        bytes.push(data[at]); zeroRun = data[at] === 0 ? zeroRun + 1 : 0;
      }
      function bits(count) {
        var value = 0, i;
        if (count > 32 || bit + count > bytes.length * 8) { throw new Error('sps'); }
        for (i = 0; i < count; i += 1) { value = value * 2 + ((bytes[bit >>> 3] >>> (7 - (bit & 7))) & 1); bit += 1; }
        return value;
      }
      function ue() { var zeros = 0; while (!bits(1)) { zeros += 1; if (zeros > 30) { throw new Error('sps'); } } return Math.pow(2, zeros) - 1 + (zeros ? bits(zeros) : 0); }
      function se() { var value = ue(); return value & 1 ? (value + 1) / 2 : -value / 2; }
      function scaling(count) { var last = 8, next = 8, i; for (i = 0; i < count; i += 1) { if (next) { next = (last + se() + 256) % 256; } if (next) { last = next; } } }
      try {
        var result = { profileIdc: bits(8), constraintFlags: bits(8), levelIdc: bits(8) };
        ue(); result.chromaFormatIdc = 1; result.bitDepthLuma = 8; result.bitDepthChroma = 8;
        if ([100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].indexOf(result.profileIdc) >= 0) {
          result.chromaFormatIdc = ue(); if (result.chromaFormatIdc > 3) { throw new Error('sps'); }
          if (result.chromaFormatIdc === 3) { bits(1); }
          result.bitDepthLuma = ue() + 8; result.bitDepthChroma = ue() + 8; bits(1);
          if (bits(1)) { var lists = result.chromaFormatIdc === 3 ? 12 : 8, list; for (list = 0; list < lists; list += 1) { if (bits(1)) { scaling(list < 6 ? 16 : 64); } } }
        }
        ue(); var orderType = ue(), cycle, i;
        if (orderType === 0) { ue(); }
        else if (orderType === 1) { bits(1); se(); se(); cycle = ue(); if (cycle > 256) { throw new Error('sps'); } for (i = 0; i < cycle; i += 1) { se(); } }
        else if (orderType > 2) { throw new Error('sps'); }
        result.maxNumRefFrames = ue(); bits(1);
        result.codedWidth = (ue() + 1) * 16; var heightMap = ue() + 1;
        result.frameMbsOnlyFlag = bits(1); result.mbAdaptiveFrameFieldFlag = result.frameMbsOnlyFlag ? 0 : bits(1);
        result.codedHeight = heightMap * 16 * (2 - result.frameMbsOnlyFlag);
        if (result.codedWidth > 16384 || result.codedHeight > 16384 || result.bitDepthLuma > 16 || result.bitDepthChroma > 16) { throw new Error('sps'); }
        if (!report.avcSps) { report.avcSps = []; }
        if (report.avcSps.length < 4) { report.avcSps.push(result); }
      } catch (ignoreSps) { error('sps_parse_failed'); }
    }
    function mdat(start, end) {
      var at = start, length, nalType, count = 0, counts = {};
      while (at + 4 <= end) {
        if (count >= 100000) { error('nal_limit'); return; }
        length = u32(at); at += 4;
        if (length < 1 || at + length > end) { return; } // Non-AVC media is not a malformed MP4.
        nalType = data[at] & 31; counts[nalType] = (counts[nalType] || 0) + 1;
        if (nalType === 7 && (!report.avcSps || report.avcSps.length < 4)) { sps(at, at + length); }
        at += length; count += 1;
      }
      if (at === end && count) { report.avcNalCounts = counts; }
    }
    function trun(start, end, fragment) {
      if (end - start < 8) { error('truncated_trun'); return; }
      var version = data[start], flags = u32(start) & 16777215, count = u32(start + 4), at = start + 8;
      var firstFlags = null, defaultFlags = fragment.defaultFlags, defaultDuration = fragment.defaultDuration;
      var keyframes = 0, minDuration = null, maxDuration = null, minCts = null, maxCts = null, i, duration, sampleFlags, cts;
      if (count > 50000) { error('sample_limit'); return; }
      if (flags & 1) { at += 4; }
      if (flags & 4) { if (at + 4 > end) { error('truncated_trun'); return; } firstFlags = u32(at); at += 4; }
      for (i = 0; i < count; i += 1) {
        duration = defaultDuration;
        sampleFlags = i === 0 && firstFlags !== null ? firstFlags : defaultFlags;
        cts = 0;
        if (flags & 256) { if (at + 4 > end) { error('truncated_trun'); return; } duration = u32(at); at += 4; }
        if (flags & 512) { at += 4; }
        if (flags & 1024) { if (at + 4 > end) { error('truncated_trun'); return; } sampleFlags = u32(at); at += 4; }
        if (flags & 2048) { if (at + 4 > end) { error('truncated_trun'); return; } cts = version === 1 ? i32(at) : u32(at); at += 4; }
        if (at > end) { error('truncated_trun'); return; }
        if (sampleFlags !== null && !(sampleFlags & 65536) && ((sampleFlags >>> 24) & 3) !== 1) { keyframes += 1; }
        if (i === 0) { fragment.firstSampleSync = sampleFlags === null ? null : !(sampleFlags & 65536) && ((sampleFlags >>> 24) & 3) !== 1; fragment.firstCompositionOffset = cts; }
        if (duration !== null) { minDuration = minDuration === null ? duration : Math.min(minDuration, duration); maxDuration = maxDuration === null ? duration : Math.max(maxDuration, duration); }
        minCts = minCts === null ? cts : Math.min(minCts, cts); maxCts = maxCts === null ? cts : Math.max(maxCts, cts);
      }
      fragment.sampleCount = (fragment.sampleCount || 0) + count;
      fragment.keyframeCount = (fragment.keyframeCount || 0) + keyframes;
      fragment.minDuration = minDuration; fragment.maxDuration = maxDuration;
      fragment.minCompositionOffset = minCts; fragment.maxCompositionOffset = maxCts;
    }
    function walk(start, end, track, fragment, depth) {
      if (depth > 9) { error('depth_limit'); return; }
      var at = start, size, header, name, payload, next, flags, field;
      while (at + 8 <= end) {
        visited += 1; if (visited > 2048) { error('box_limit'); return; }
        size = u32(at); header = 8; name = type(at + 4);
        if (size === 1) { if (at + 16 > end) { error('truncated_box'); return; } size = uint64(at + 8); header = 16; }
        else if (size === 0) { size = end - at; }
        if (size === null || size < header || at + size > end) { error('invalid_box_size'); return; }
        payload = at + header; next = at + size;
        if (name === 'trak') { var newTrack = {}; walk(payload, next, newTrack, fragment, depth + 1); if (typeof newTrack.id === 'number' && typeof newTrack.timescale === 'number') { report.tracks.push(newTrack); } }
        else if (name === 'traf') { var newFragment = { defaultFlags: null, defaultDuration: null }; walk(payload, next, track, newFragment, depth + 1); delete newFragment.defaultFlags; delete newFragment.defaultDuration; report.fragments.push(newFragment); }
        else if (/^(moov|mdia|minf|stbl|mvex|moof)$/.test(name)) { walk(payload, next, track, fragment, depth + 1); }
        else if (name === 'tkhd' && track && next - payload >= (data[payload] === 1 ? 24 : 16)) { track.id = u32(payload + (data[payload] === 1 ? 20 : 12)); }
        else if (name === 'mdhd' && track && next - payload >= (data[payload] === 1 ? 24 : 16)) { track.timescale = u32(payload + (data[payload] === 1 ? 20 : 12)); }
        else if (name === 'tfhd' && fragment && next - payload >= 8) {
          flags = u32(payload) & 16777215; fragment.trackId = u32(payload + 4); field = payload + 8;
          if (flags & 1) { field += 8; } if (flags & 2) { field += 4; }
          if (flags & 8) { if (field + 4 > next) { error('truncated_tfhd'); return; } fragment.defaultDuration = u32(field); field += 4; }
          if (flags & 16) { field += 4; }
          if (flags & 32) { if (field + 4 > next) { error('truncated_tfhd'); return; } fragment.defaultFlags = u32(field); }
        }
        else if (name === 'tfdt' && fragment && next - payload >= (data[payload] === 1 ? 12 : 8)) { fragment.baseDecodeTime = data[payload] === 1 ? uint64(payload + 4) : u32(payload + 4); }
        else if (name === 'trun' && fragment) { trun(payload, next, fragment); }
        else if (name === 'mdat') { mdat(payload, next); }
        at = next;
      }
      if (at !== end) { error('trailing_bytes'); }
    }
    walk(0, data.byteLength, null, null, 0);
    return report;
  }
  return inspect;
}));
