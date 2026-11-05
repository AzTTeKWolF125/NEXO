(function (root) {
  'use strict';
  var runtime = root.Nexo.runtime;
  var exit = runtime.exit;

  runtime.netcastEdition = true;
  runtime.detect = function () { return runtime.classify('netcast', 'unknown'); };
  runtime.exit = function () {
    try {
      if (typeof root.NetCastExit === 'function') { root.NetCastExit(); return true; }
      if (typeof root.NetCastBack === 'function') { root.NetCastBack(); return true; }
    } catch (ignore) {}
    return exit();
  };
}(this));
