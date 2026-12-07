import Foundation

extension AssemblyCatalog {
    static let batch4Entries: [Entry] = [
        Entry(info: AssemblyInfo(
            name: "rubiks_cube",
            summary: "A 3x3x3 puzzle cube: a black core under a 3 by 3 grid of coloured stickers on each of its six faces (white opposite yellow, red opposite orange, blue opposite green).",
            parameters: [],
            partNames: ["core", "white_face", "yellow_face", "red_face", "orange_face", "blue_face", "green_face"]),
              build: buildRubiksCube)
    ]

    /// Black core plus six faces of nine stickers. Each face is three rows of three (a row is one box with `copies`), so the
    /// grid lines are the black core showing between the stickers, exactly like the real puzzle.
    private static func buildRubiksCube(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        b.add("box", "core", "plastic", color: "black") { $0.size = [2.98, 2.98, 2.98]; $0.bevel = 0.08 }
        // axis index, sign, colour
        let faces: [(axis: Int, sign: Float, colour: String)] = [
            (1, 1, "white"), (1, -1, "yellow"), (2, 1, "red"), (2, -1, "orange"), (0, 1, "blue"), (0, -1, "green")]
        for face in faces {
            let u = (face.axis + 1) % 3, v = (face.axis + 2) % 3
            for row in -1...1 {
                var pos = [0.0, 0.0, 0.0]
                pos[face.axis] = Double(face.sign) * 1.5
                pos[u] = -1
                pos[v] = Double(row)
                var size: [Float] = [0, 0, 0]
                size[face.axis] = 0.05; size[u] = 0.88; size[v] = 0.88
                var step: [Float] = [0, 0, 0]
                step[u] = 1
                let name = row == 0 ? face.colour + "_face" : face.colour + (row < 0 ? "_row_low" : "_row_high")
                b.add("box", name, "plastic", at: pos, color: face.colour) {
                    $0.size = size; $0.bevel = 0.03; $0.copies = StageCopies(n: 3, step: step)
                }
            }
        }
        return b.parts
    }
}
