package app.resonance.resonance

import com.ryanheise.audioservice.AudioServiceActivity

// audio_service needs its own activity subclass to keep the engine alive for background playback.
class MainActivity : AudioServiceActivity()
