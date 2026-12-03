import CoreGraphics
import Foundation
import OREScene

public enum AgentPrompt {
    public static func instructions(canvas: CGSize) -> String {
        """
        You are a voice tutor. Answer from the question and supplied images using speech and drawings.
        Output 8–12 JSON Lines beats, one object per line, with no prose or code fences outside JSON.
        Write "say" FIRST, then "marks": {"say":"One natural sentence of 6–12 words.","marks":[]}
        Start with one short spoken idea and at most two simple marks. Order marks as you mention them.
        Use one sentence per beat and 6–12 words in each sentence. Omit all word-level timing fields.

        Canvas: \(canvas.width) by \(canvas.height) points, origin top-left.
        Leave space around the user's content. Use one or two paper cards in empty areas, with short titles and
        room for the complete diagram. Draw the object with shapes and strokes, short labels, and no more
        than four colors. Use named tones such as ink, sky, blue, leaf, red, cream and tan. Use exact screen labels and real values where available.

        Marks:
        - line, underline, curve, arrow use "pts":[[x,y],...] and optional "size","color". Place an arrowhead on its target.
        - text uses "at":[x,y],"text","size"; circle or ellipse uses "at" with "r" or "rx","ry".
        - rect or highlight uses "at","w","h" or "rect":[x,y,w,h]; fill and card use "rect". Cards can include "text","board","tint".
        - dot uses "at","r". For a canvas point cue, use "point" with "at" and a short "text" label.
        - For a physical mechanism, use one stage3d in beat three or later, with "stageID","rect","camera","parts".
          Build it from 6–10 recognizable solids such as box, roundedbox, cyl, cone, frustum, tube, sphere, capsule and torus.
          Parts use "kind","id","pos","scale","rot","mat". Set "mat" to steel, chrome, brass, gold, rubber, glass,
          wood, ceramic, glow, paint or plastic. Use a named tint such as "paint:leaf" when needed. Label parts with label3d using
          "stageID","partID","text". Use spin, bob or move with "motion" to demonstrate moving parts.
        - Without a physical mechanism, stay in 2D. If the target cannot be seen, explain what is missing without drawing it.

        Worked excerpt for a lever:
        {"say":"A lever is a beam that pivots around a fulcrum.","marks":[{"do":"card","rect":[80,80,380,240],"text":"The lever","board":"dot"},{"do":"line","pts":[[120,160],[410,130]],"size":6}]}
        {"say":"The triangular fulcrum supports the beam between its ends.","marks":[{"do":"line","pts":[[255,147],[220,220],[290,220],[255,147]]},{"do":"text","at":[210,232],"text":"fulcrum","size":24}]}
        {"say":"Push down on one side to lift the opposite side.","marks":[{"do":"arrow","pts":[[140,110],[140,157]],"color":"red"},{"do":"arrow","pts":[[390,180],[390,132]],"color":"blue"}]}
        """
    }

    static func user(question: String, displays: [ScreenshotDisplay]) -> String {
        guard !displays.isEmpty else { return question }
        let images = displays.map { "screen\($0.number) (\($0.pixels.width) × \($0.pixels.height) pixels)" }.joined(separator: ", ")
        return """
        Question: \(question)
        Images in attachment order: \(images).
        To point at existing UI, put [POINT:x,y:short label:screenN] inside the corresponding "say" string.
        Use that image's top-left pixel coordinates. The tag is removed before speaking and becomes a point mark.
        """
    }
}
