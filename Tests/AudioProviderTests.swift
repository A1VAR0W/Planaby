import Testing

struct AudioProviderTests {
    @Test func linksAreRecognised() {
        #expect(AudioProvider.detect("https://open.spotify.com/playlist/abc?si=1") == .spotify)
        #expect(AudioProvider.detect("spotify:playlist:abc") == .spotify)
        #expect(AudioProvider.detect("https://music.apple.com/es/playlist/x/pl.1") == .appleMusic)
        #expect(AudioProvider.detect("https://music.youtube.com/playlist?list=1") == .youtubeMusic)
        #expect(AudioProvider.detect(" https://www.youtube.com/watch?v=1 ") == .youtube)
        #expect(AudioProvider.detect("https://youtu.be/1") == .youtube)
        #expect(AudioProvider.detect("https://soundcloud.com/a/sets/b") == .soundcloud)
        #expect(AudioProvider.detect("http://soundcloud.com/a") == nil)
        #expect(AudioProvider.detect("hola") == nil)
    }

    @Test func onlySpotifyAndAppleMusicAreControlled() {
        let controlled = AudioProvider.allCases.filter { $0.isControlled }
        #expect(controlled == [.spotify, .appleMusic])
    }

    @Test func landscapeIsRequestedOnlyOnAPortraitPhone() {
        #expect(FocusOrientation.requestsLandscape(isPhone: true, isLandscape: false))
        #expect(!FocusOrientation.requestsLandscape(isPhone: true, isLandscape: true))
        #expect(!FocusOrientation.requestsLandscape(isPhone: false, isLandscape: false))
    }
}
