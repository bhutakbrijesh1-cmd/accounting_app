import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'services/supabase_signaling_service.dart';

class CallingPage extends StatefulWidget {
  final String otherUserName;
  final String otherUserId;
  final bool isIncoming;
  final SupabaseSignalingService signaling;
  final dynamic incomingOffer;

  const CallingPage({
    super.key,
    required this.otherUserName,
    required this.otherUserId,
    required this.signaling,
    this.isIncoming = false,
    this.incomingOffer,
  });

  @override
  State<CallingPage> createState() => _CallingPageState();
}

class _CallingPageState extends State<CallingPage> {
  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();
  final Completer<void> _initCompleter = Completer<void>();
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  final List<RTCIceCandidate> _queuedRemoteCandidates = [];
  bool _isRemoteDescriptionSet = false;

  bool _isMuted = false;
  bool _isSpeakerOn = true;
  bool _isConnected = false;
  bool _isEnding = false;

  Timer? _timer;
  int _seconds = 0;

  final Map<String, dynamic> _configuration = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
      {'urls': 'stun:stun2.l.google.com:19302'},
    ],
    'sdpSemantics': 'unified-plan',
  };

  @override
  void initState() {
    super.initState();
    _initWebRTC();
  }

  Future<void> _initWebRTC() async {
    try {
      await _localRenderer.initialize();
      await _remoteRenderer.initialize();

      _peerConnection = await createPeerConnection(_configuration);

      _peerConnection!.onIceCandidate = (candidate) {
        if (candidate.candidate != null) {
          widget.signaling.sendIceCandidate(
            widget.otherUserId,
            candidate.toMap(),
          );
        }
      };

      _peerConnection!.onTrack = (event) {
        if (event.track.kind == 'audio') {
          if (mounted) {
            setState(() {
              _remoteRenderer.srcObject = event.streams[0];
              _isConnected = true;
            });
          }
        }
      };

      _peerConnection!.onConnectionState = (state) {
        debugPrint('Connection State Changed: $state');
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _setConnected();
        }
      };

      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': false,
      });

      _localStream!.getTracks().forEach((track) {
        _peerConnection!.addTrack(track, _localStream!);
      });

      if (mounted) {
        setState(() {
          _localRenderer.srcObject = _localStream;
        });
      }

      widget.signaling.onIceCandidateReceived = (from, data) {
        try {
          final String candidateStr = data['candidate'] ?? '';
          if (candidateStr.isEmpty) return;

          final String sdpMid = data['sdpMid'] ?? '';
          final dynamic lineIdx = data['sdpMLineIndex'];
          final int sdpMLineIndex = (lineIdx is int)
              ? lineIdx
              : (int.tryParse(lineIdx?.toString() ?? '0') ?? 0);

          final candidate = RTCIceCandidate(
            candidateStr,
            sdpMid,
            sdpMLineIndex,
          );
          if (_isRemoteDescriptionSet) {
            _peerConnection!.addCandidate(candidate);
          } else {
            _queuedRemoteCandidates.add(candidate);
          }
        } catch (e) {
          debugPrint('Process ICE Candidate Error: $e');
        }
      };

      widget.signaling.onCallEnded = () {
        if (!_isEnding && mounted) {
          _isEnding = true;
          Navigator.of(context).pop();
        }
      };

      if (!widget.isIncoming) {
        _makeCall();
      }

      _initCompleter.complete();
    } catch (e) {
      debugPrint('Init WebRTC Error: $e');
      _initCompleter.completeError(e);
    }
  }

  void _setConnected() {
    if (_isConnected) return;
    if (mounted) {
      setState(() {
        _isConnected = true;
      });
      _startTimer();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          _seconds++;
        });
      }
    });
  }

  String _formatDuration(int seconds) {
    final int minutes = seconds ~/ 60;
    final int remainingSeconds = seconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${remainingSeconds.toString().padLeft(2, '0')}';
  }

  Future<void> _makeCall() async {
    final RTCSessionDescription offer = await _peerConnection!.createOffer();
    await _peerConnection!.setLocalDescription(offer);
    widget.signaling.sendOffer(widget.otherUserId, offer.toMap());

    widget.signaling.onAnswerReceived = (from, sdp) async {
      final description = RTCSessionDescription(sdp['sdp'], sdp['type']);
      await _peerConnection!.setRemoteDescription(description);
      _isRemoteDescriptionSet = true;
      for (var cand in _queuedRemoteCandidates) {
        await _peerConnection!.addCandidate(cand);
      }
      _queuedRemoteCandidates.clear();
      if (mounted) setState(() => _isConnected = true);
    };
  }

  Future<void> _acceptCall() async {
    if (_isEnding) return;

    // Ensure initialization is finished before proceeding
    if (!_initCompleter.isCompleted) {
      debugPrint('Waiting for initialization...');
      await _initCompleter.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          debugPrint('Call Initialization timed out');
        },
      );
    }

    if (_peerConnection == null) {
      debugPrint('PeerConnection is still null');
      return;
    }

    try {
      final offer = widget.incomingOffer;
      final dynamic sdpData = offer['sdp'];

      // Extract SDP correctly from potentially nested structure
      String sdpString = '';
      String sdpType = 'offer';

      if (sdpData is Map) {
        sdpString = sdpData['sdp'] ?? '';
        sdpType = sdpData['type'] ?? 'offer';
      } else if (offer is Map) {
        sdpString = offer['sdp'] ?? '';
        sdpType = offer['type'] ?? 'offer';
      }

      if (sdpString.isEmpty) {
        debugPrint('Error: SDP String is empty');
        return;
      }

      await _peerConnection!.setRemoteDescription(
        RTCSessionDescription(sdpString, sdpType),
      );
      _isRemoteDescriptionSet = true;

      // Add any candidates that arrived while waiting
      for (var cand in _queuedRemoteCandidates) {
        await _peerConnection!.addCandidate(cand);
      }
      _queuedRemoteCandidates.clear();

      final RTCSessionDescription answer = await _peerConnection!
          .createAnswer();
      await _peerConnection!.setLocalDescription(answer);
      widget.signaling.sendAnswer(widget.otherUserId, answer.toMap());

      _setConnected();
    } catch (e) {
      debugPrint('Accept Call Error: $e');
    }
  }

  void _toggleMute() {
    setState(() {
      _isMuted = !_isMuted;
      _localStream?.getAudioTracks().forEach(
        (track) => track.enabled = !_isMuted,
      );
    });
  }

  void _toggleSpeaker() {
    setState(() {
      _isSpeakerOn = !_isSpeakerOn;
      Helper.setSpeakerphoneOn(_isSpeakerOn);
    });
  }

  void _endCall() {
    if (_isEnding) return;
    _isEnding = true;
    _timer?.cancel();
    widget.signaling.endCall(widget.otherUserId);
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    _localStream?.dispose();
    _peerConnection?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E2428), // WhatsApp dark call background
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.lock, size: 14, color: Colors.white54),
                const SizedBox(width: 6),
                Text(
                  'End-to-end encrypted',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.6),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            CircleAvatar(
              radius: 65,
              backgroundColor: Colors.teal.withOpacity(0.2),
              child: const Icon(Icons.person, size: 90, color: Colors.teal),
            ),
            const SizedBox(height: 10),
            Text(
              widget.otherUserName,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 32,
                fontWeight: FontWeight.w400,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _isConnected
                  ? _formatDuration(_seconds)
                  : (widget.isIncoming ? 'Incoming audio call' : 'Ringing'),
              style: TextStyle(
                color: Colors.white.withOpacity(0.7),
                fontSize: 18,
              ),
            ),

            // Hidden video renderers (needed for audio routing in some plugins)
            SizedBox(width: 1, height: 1, child: RTCVideoView(_localRenderer)),
            SizedBox(width: 1, height: 1, child: RTCVideoView(_remoteRenderer)),

            const Spacer(),

            Container(
              padding: const EdgeInsets.only(bottom: 40),
              decoration: BoxDecoration(
                color: const Color(0xFF232D36).withOpacity(0.8),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(30),
                  topRight: Radius.circular(30),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 20),
                  const Icon(Icons.keyboard_arrow_up, color: Colors.white54),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _actionButton(
                        onPressed: _toggleSpeaker,
                        icon: _isSpeakerOn ? Icons.volume_up : Icons.volume_off,
                        color: _isSpeakerOn ? Colors.white : Colors.transparent,
                        iconColor: _isSpeakerOn ? Colors.black : Colors.white,
                      ),
                      _actionButton(
                        onPressed: () => {}, // message action placeholder
                        icon: Icons.chat,
                        color: Colors.transparent,
                        iconColor: Colors.white,
                      ),
                      _actionButton(
                        onPressed: _toggleMute,
                        icon: _isMuted ? Icons.mic_off : Icons.mic,
                        color: _isMuted ? Colors.white : Colors.transparent,
                        iconColor: _isMuted ? Colors.black : Colors.white,
                      ),
                    ],
                  ),
                  const SizedBox(height: 15),
                  Row(
                    mainAxisAlignment: widget.isIncoming && !_isConnected
                        ? MainAxisAlignment.spaceEvenly
                        : MainAxisAlignment.center,
                    children: [
                      if (widget.isIncoming && !_isConnected)
                        GestureDetector(
                          onTap: _endCall,
                          child: Container(
                            width: 70,
                            height: 70,
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.call_end,
                              color: Colors.white,
                              size: 35,
                            ),
                          ),
                        ),

                      if (widget.isIncoming && !_isConnected)
                        GestureDetector(
                          onTap: _acceptCall,
                          child: Container(
                            width: 70,
                            height: 70,
                            decoration: const BoxDecoration(
                              color: Colors.green,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.call,
                              color: Colors.white,
                              size: 35,
                            ),
                          ),
                        )
                      else
                        GestureDetector(
                          onTap: _endCall,
                          child: Container(
                            width: 70,
                            height: 70,
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.call_end,
                              color: Colors.white,
                              size: 35,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionButton({
    required VoidCallback onPressed,
    required IconData icon,
    required Color color,
    required Color iconColor,
    double size = 50,
  }) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(size / 2),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: Icon(icon, color: iconColor, size: size * 0.5),
      ),
    );
  }
}
