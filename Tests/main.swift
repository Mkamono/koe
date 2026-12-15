import Foundation

precondition(Context.words("画面でRayvy、Terraform GitHubを使う。") == ["Rayvy","Terraform","GitHub"])
precondition(Context.words("ID abcd12345 aaa_bbbb 123456") == [])
for rate in [16000,48000,384000] {
    var stream = Segments()
    var sent = 0, received = 0
    var committed = 0
    let samples = [Float](repeating:0.1,count:1024)
    for i in 0..<(rate*32/1024) {
        samples.withUnsafeBufferPointer {
            stream.append($0,rms:0.1,rate:rate)
        }
        sent += 4096
        if i % 25 == 0, let req = stream.next(rate:UInt32(rate),stopping:false,preview:true) {
            precondition(req.packet.count <= 32_000_000)
            if req.kind == .commit {received += req.packet.count-8; committed += 1}
        }
    }
    while let req = stream.next(rate:UInt32(rate),stopping:true,preview:false) {
        received += req.packet.count-8
        if req.kind == .final {break}
    }
    precondition(committed >= 2 && received == sent)
}
print("Context and segmentation OK")

for state in MenuIcon.allCases {
    let icon = state.image
    precondition(icon.size.width == 18 && icon.size.height == 18)
    precondition(icon.isTemplate == (state == .idle))
    precondition(icon.accessibilityDescription == "Koe")
}
print("Menu icon states OK")
