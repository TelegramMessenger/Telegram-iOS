import XCTest
@testable import XPostPreview

final class XPostPreviewTests: XCTestCase {
    func testUrlTokenParserAndSelector() throws {
        let ref = XPostUrlParser.parse("https://x.com/__space_cat__/status/2125828929290408246/video/1?s=20")
        XCTAssertEqual(ref?.tweetId, "2125828929290408246")
        XCTAssertEqual(ref?.mediaIndex, 1)
        XCTAssertNil(XPostUrlParser.parse("https://notx.com/alice/status/123"))
        XCTAssertEqual(XPostUrlParser.classifyVideoUrl("https://video.twimg.com/vid/720x720/a.mp4?tag=12"), .mp4)
        XCTAssertEqual(XPostUrlParser.classifyVideoUrl("https://video.twimg.com/pl/m.m3u8?v=1"), .hls)
        XCTAssertEqual(XPostSyndicationClient.computeToken(tweetId: "20"), "6dq1a2xwd93")
        XCTAssertEqual(XPostSyndicationClient.computeToken(tweetId: "2125828929290408246"), "55ihl5nfr3a")

        let json = """
        {"id_str":"2125828929290408246","lang":"ar","text":"🚀 A &amp; B @bob https://t.co/s","display_text_range":[0,16],
         "user":{"name":"Space Cat","screen_name":"__space_cat__","is_blue_verified":true},
         "entities":{"user_mentions":[{"screen_name":"bob","indices":[12,16]}]},
         "mediaDetails":[{"type":"video","media_url_https":"https://pbs.twimg.com/p.jpg","url":"https://t.co/s","original_info":{"width":1280,"height":720},
          "video_info":{"duration_millis":9000,"variants":[
            {"content_type":"application/x-mpegURL","url":"https://video.twimg.com/pl.m3u8?tag=12"},
            {"content_type":"video/mp4","bitrate":2176000,"url":"https://video.twimg.com/vid/avc1/1280x720/v.mp4?tag=12"},
            {"content_type":"video/mp4","bitrate":9000000,"url":"https://video.twimg.com/vid/avc1/3840x2160/4k.mp4?tag=12"}]}}]}
        """
        let post = try XPostSyndicationParser.parse(jsonString: json)
        XCTAssertTrue(post.isRtl && post.isVerified)
        XCTAssertEqual(post.plainText, "🚀 A & B @bob")
        XCTAssertEqual(post.entities.count, 1)
        let sel = XVideoVariantSelector.selectPrimaryVideo(from: post, mediaIndex: 1)
        XCTAssertEqual(sel?.url, "https://video.twimg.com/vid/avc1/1280x720/v.mp4?tag=12")
        XCTAssertEqual(sel?.fallbackHlsUrl, "https://video.twimg.com/pl.m3u8?tag=12")
        XCTAssertThrowsError(try XPostSyndicationParser.parse(jsonString: #"{"__typename":"TweetTombstone"}"#))
    }
}
