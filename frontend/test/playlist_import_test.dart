import 'package:flutter_test/flutter_test.dart';
import 'package:resonance/widgets/playlist_import.dart';

void main() {
  test('recognises playlist links from each service', () {
    expect(isPlaylistLink('https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=x'), isTrue);
    expect(isPlaylistLink('https://open.spotify.com/intl-de/album/1A2B3c'), isTrue);
    expect(isPlaylistLink('https://music.youtube.com/playlist?list=RDCLAK5uy_abc'), isTrue);
    expect(isPlaylistLink('https://www.youtube.com/watch?v=abc&list=PL123'), isTrue);
    expect(isPlaylistLink('https://soundcloud.com/someone/sets/mix'), isTrue);
    expect(isPlaylistLink('https://open.spotify.com/track/abc'), isFalse);
    expect(isPlaylistLink('daft punk'), isFalse);
  });
}
