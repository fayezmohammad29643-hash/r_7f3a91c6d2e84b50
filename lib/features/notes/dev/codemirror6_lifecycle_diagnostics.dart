/// Test-only counters and session fencing for the isolated CodeMirror WebView.
///
/// This deliberately does not own document persistence or production editor state.
class CodeMirrorLifecycleDiagnostics {
  int _sessionGeneration = 0;
  bool _disposed = false;
  bool _backgrounded = false;
  DateTime? _lastHeartbeatAt;
  bool _stallReportedForCurrentGap = false;
  String? _lastViewport;

  int get sessionGeneration => _sessionGeneration;
  int get webViewRecreations => _sessionGeneration > 0
      ? _sessionGeneration - 1
      : 0;
  int get backgroundTransitions => _backgroundTransitions;
  int get resumeTransitions => _resumeTransitions;
  int get viewportChanges => _viewportChanges;
  int get suspectedStalls => _suspectedStalls;
  int get staleMessages => _staleMessages;
  int get maximumHeartbeatGapMs => _maximumHeartbeatGapMs;
  bool get isBackgrounded => _backgrounded;

  int _backgroundTransitions = 0;
  int _resumeTransitions = 0;
  int _viewportChanges = 0;
  int _suspectedStalls = 0;
  int _staleMessages = 0;
  int _maximumHeartbeatGapMs = 0;

  int beginSession() {
    if (_disposed) {
      throw StateError('Cannot start a WebView session after disposal.');
    }
    _sessionGeneration += 1;
    _lastHeartbeatAt = null;
    _stallReportedForCurrentGap = false;
    return _sessionGeneration;
  }

  bool isCurrentSession(int generation) =>
      !_disposed && generation == _sessionGeneration;

  void dispose() {
    _disposed = true;
  }

  void recordStaleMessage() {
    _staleMessages += 1;
  }

  void recordBackgrounded() {
    if (_backgrounded) return;
    _backgrounded = true;
    _backgroundTransitions += 1;
    _lastHeartbeatAt = null;
    _stallReportedForCurrentGap = false;
  }

  /// Returns true only when this call closes a recorded background interval.
  bool recordResumed() {
    if (!_backgrounded) return false;
    _backgrounded = false;
    _resumeTransitions += 1;
    _lastHeartbeatAt = null;
    _stallReportedForCurrentGap = false;
    return true;
  }

  /// The first size is a baseline; only subsequent size changes are counted.
  bool recordViewport(String viewport) {
    final previous = _lastViewport;
    _lastViewport = viewport;
    if (previous == null || previous == viewport) return false;
    _viewportChanges += 1;
    return true;
  }

  void recordHeartbeat(DateTime timestamp) {
    final previous = _lastHeartbeatAt;
    if (previous != null) {
      final gap = timestamp.difference(previous).inMilliseconds;
      if (gap > _maximumHeartbeatGapMs) {
        _maximumHeartbeatGapMs = gap;
      }
    }
    _lastHeartbeatAt = timestamp;
    _stallReportedForCurrentGap = false;
  }

  /// Counts one suspected foreground stall for each heartbeat gap.
  ///
  /// Background intervals reset the heartbeat baseline and are not classified
  /// as WebView stalls because Android may throttle background timers.
  bool detectStall(DateTime now, Duration threshold) {
    final lastHeartbeat = _lastHeartbeatAt;
    if (_backgrounded ||
        lastHeartbeat == null ||
        _stallReportedForCurrentGap ||
        now.difference(lastHeartbeat) <= threshold) {
      return false;
    }

    _stallReportedForCurrentGap = true;
    _suspectedStalls += 1;
    return true;
  }
}
