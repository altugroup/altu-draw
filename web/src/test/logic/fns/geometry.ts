// SPDX-License-Identifier: AGPL-3.0-or-later

import * as camera from "../../../app/_lib/board/camera";
import * as content from "../../../app/_lib/board/content";
import * as fill from "../../../app/_lib/board/fill";
import * as geometry from "../../../app/_lib/board/geometry";
import * as hitTest from "../../../app/_lib/board/hitTest";
import * as eraser from "../../../app/_lib/board/input/eraser";
import * as layers from "../../../app/_lib/board/layers";
import * as selection from "../../../app/_lib/board/selection";
import { takeItems } from "../../../app/_lib/board/engine/liveEdit";
import { area, withIds, type FnSpec, type In } from "../harness";

/** Geometry, camera, hit-testing, eraser, selection, fill and layers. */
export const GEOMETRY_FNS: FnSpec[] = [
  ...area("geometry", "_lib/board/geometry.ts", {
    "geometry.distance": {
      input: { a: "Point", b: "Point" },
      output: "number",
      run: (i: In) => geometry.distance(i.a, i.b),
    },
    "geometry.distanceToSegment": {
      input: { a: "Point", b: "Point", p: "Point" },
      output: "number",
      run: (i: In) => geometry.distanceToSegment(i.p, i.a, i.b),
    },
    "geometry.segmentDistance": {
      input: { a: "Point", b: "Point", c: "Point", d: "Point" },
      notes: "0 only when the segments properly cross; touching or collinear segments go through the point distances.",
      output: "number",
      run: (i: In) => geometry.segmentDistance(i.a, i.b, i.c, i.d),
    },
    "geometry.segmentToRingDistance": {
      input: { a: "Point", b: "Point", center: "Point", r: "number" },
      output: "number",
      run: (i: In) => geometry.segmentToRingDistance(i.a, i.b, i.center, i.r),
    },
    "geometry.shapeFromDrag": {
      input: { end: "Point", kind: "ShapeKind", start: "Point" },
      output: "StrokeGeometry | null",
      run: (i: In) => geometry.shapeFromDrag(i.kind, i.start, i.end),
    },
    "geometry.outlinePolyline": {
      input: { geometry: "StrokeGeometry (not a circle)" },
      output: "Point[]",
      run: (i: In) => geometry.outlinePolyline(i.geometry),
    },
    "geometry.isClosedShape": {
      input: { geometry: "StrokeGeometry" },
      output: "boolean",
      run: (i: In) => geometry.isClosedShape(i.geometry),
    },
    "geometry.geometryBounds": {
      input: { geometry: "StrokeGeometry" },
      output: "Rect",
      run: (i: In) => geometry.geometryBounds(i.geometry),
    },
    "geometry.pointsBounds": {
      input: { points: "Point[]" },
      notes: "An empty list gives minX = minY = Infinity and maxX = maxY = -Infinity.",
      output: "Rect",
      run: (i: In) => geometry.pointsBounds(i.points),
    },
    "geometry.padRect": {
      input: { pad: "number", rect: "Rect" },
      output: "Rect",
      run: (i: In) => geometry.padRect(i.rect, i.pad),
    },
    "geometry.unionRect": {
      input: { a: "Rect | null", b: "Rect" },
      output: "Rect",
      run: (i: In) => geometry.unionRect(i.a, i.b),
    },
    "geometry.rectsOverlap": {
      input: { a: "Rect", b: "Rect" },
      notes: "Touching edges overlap.",
      output: "boolean",
      run: (i: In) => geometry.rectsOverlap(i.a, i.b),
    },
    "geometry.strokeInkBounds": {
      input: { stroke: "Stroke" },
      output: "Rect",
      run: (i: In) => geometry.strokeInkBounds(i.stroke),
    },
    "geometry.translateGeometry": {
      input: { dx: "number", dy: "number", geometry: "StrokeGeometry" },
      output: "StrokeGeometry",
      run: (i: In) => geometry.translateGeometry(i.geometry, i.dx, i.dy),
    },
    "geometry.scaleGeometry": {
      input: { factor: "number", geometry: "StrokeGeometry", origin: "Point" },
      output: "StrokeGeometry",
      run: (i: In) => geometry.scaleGeometry(i.geometry, i.origin, i.factor),
    },
    "geometry.firstPoint": {
      input: { geometry: "StrokeGeometry" },
      output: "Point",
      run: (i: In) => geometry.firstPoint(i.geometry),
    },
  }),

  ...area("camera", "_lib/board/camera.ts", {
    "camera.constants": {
      input: {},
      kind: "constant",
      output: "{ INITIAL_CAMERA: Camera, MAX_ZOOM, MIN_ZOOM, ZOOM_SLIDER: { max, min, step } }",
      run: () => ({
        INITIAL_CAMERA: camera.INITIAL_CAMERA,
        MAX_ZOOM: camera.MAX_ZOOM,
        MIN_ZOOM: camera.MIN_ZOOM,
        ZOOM_SLIDER: camera.ZOOM_SLIDER,
      }),
      symbol: "MIN_ZOOM, MAX_ZOOM, INITIAL_CAMERA, ZOOM_SLIDER",
    },
    "camera.clampZoom": {
      input: { zoom: "number (may be NaN or ±Infinity)" },
      output: "number",
      run: (i: In) => camera.clampZoom(i.zoom),
    },
    "camera.toBoard": {
      input: { camera: "Camera", screen: "Point" },
      output: "Point",
      run: (i: In) => camera.toBoard(i.camera, i.screen),
    },
    "camera.toScreen": {
      input: { board: "Point", camera: "Camera" },
      output: "Point",
      run: (i: In) => camera.toScreen(i.camera, i.board),
    },
    "camera.zoomAround": {
      input: { anchor: "Point (screen)", camera: "Camera", zoom: "number" },
      output: "Camera",
      run: (i: In) => camera.zoomAround(i.camera, i.anchor, i.zoom),
    },
    "camera.pinToScreen": {
      input: { board: "Point", screen: "Point", zoom: "number" },
      output: "Camera",
      run: (i: In) => camera.pinToScreen(i.board, i.screen, i.zoom),
    },
    "camera.panBy": {
      input: { camera: "Camera", dx: "number", dy: "number" },
      output: "Camera",
      run: (i: In) => camera.panBy(i.camera, i.dx, i.dy),
    },
    "camera.afterResize": {
      input: { camera: "Camera", dh: "number", dw: "number" },
      output: "Camera",
      run: (i: In) => camera.afterResize(i.camera, i.dw, i.dh),
    },
    "camera.fitRect": {
      input: { height: "number", margin: "number", maxZoom: "number", rect: "Rect", width: "number" },
      notes: "Used by thumbnails (margin 0.08, maxZoom 4) and by the golden renders' fit-all view.",
      output: "Camera",
      run: (i: In) => camera.fitRect(i.rect, i.width, i.height, i.margin, i.maxZoom),
    },
    "camera.wheelZoomFactor": {
      input: { deltaY: "number" },
      output: "number",
      run: (i: In) => camera.wheelZoomFactor(i.deltaY),
    },
    "camera.wheelDeltaPx": {
      input: { event: "{ deltaMode: 0 | 1 | 2, deltaX, deltaY }", pageSize: "{ height, width }" },
      output: "{ dx, dy }",
      run: (i: In) => camera.wheelDeltaPx(i.event, i.pageSize),
    },
    "camera.zoomToSlider": {
      input: { zoom: "number" },
      output: "number",
      run: (i: In) => camera.zoomToSlider(i.zoom),
    },
    "camera.sliderToZoom": {
      input: { value: "number" },
      output: "number",
      run: (i: In) => camera.sliderToZoom(i.value),
    },
    "camera.formatZoom": {
      input: { zoom: "number" },
      notes: "Rounding follows JavaScript's Math.round (half up) and Number.toFixed.",
      output: "string",
      run: (i: In) => camera.formatZoom(i.zoom),
    },
  }),

  ...area("hitTest", "_lib/board/hitTest.ts", {
    "hitTest.segmentToStrokeDistance": {
      input: { a: "Point", b: "Point", stroke: "Stroke" },
      output: "number",
      run: (i: In) => hitTest.segmentToStrokeDistance(i.stroke, i.a, i.b),
    },
    "hitTest.sweepTouchesStroke": {
      input: { a: "Point", b: "Point", radius: "number", stroke: "Stroke" },
      output: "boolean",
      run: (i: In) => hitTest.sweepTouchesStroke(i.stroke, i.a, i.b, i.radius),
    },
    "hitTest.segmentToBoxDistance": {
      input: { a: "Point", b: "Point", box: "{ height, width, x, y }" },
      notes: "The inside of the box counts: 0 when the segment touches or enters it.",
      output: "number",
      run: (i: In) => hitTest.segmentToBoxDistance(i.box, i.a, i.b),
    },
    "hitTest.isClickArtifact": {
      input: { stroke: "Stroke", zoomWhenDrawn: "number" },
      output: "boolean",
      run: (i: In) => hitTest.isClickArtifact(i.stroke, i.zoomWhenDrawn),
    },
    "hitTest.textBoxAt": {
      input: { board: "Board", p: "Point" },
      output: "TextBox | null",
      run: (i: In) => hitTest.textBoxAt(i.board, i.p),
    },
    "hitTest.imageAt": {
      input: { board: "Board", p: "Point" },
      output: "BoardImage | null",
      run: (i: In) => hitTest.imageAt(i.board, i.p),
    },
    "hitTest.pointInRect": {
      input: { box: "{ height, width, x, y }", p: "Point" },
      notes: "Edges are inside.",
      output: "boolean",
      run: (i: In) => hitTest.pointInRect(i.p, i.box),
    },
  }),

  ...area("eraser", "_lib/board/input/eraser.ts", {
    "eraser.strokesTouchedBy": {
      input: { a: "Point", b: "Point", radius: "number (board units)", strokes: "Stroke[]" },
      notes: "The eraser removes whole strokes; nothing is split. Ids come back in board order.",
      output: "string[] (stroke ids)",
      run: (i: In) => eraser.strokesTouchedBy(i.strokes, i.a, i.b, i.radius),
    },
    "eraser.textsTouchedBy": {
      input: { a: "Point", b: "Point", radius: "number (board units)", texts: "TextBox[]" },
      notes: "Whole text boxes (LaTeX boxes too) whose rectangle is within reach. Ids come back in board order.",
      output: "string[] (text box ids)",
      run: (i: In) => eraser.textsTouchedBy(i.texts, i.a, i.b, i.radius),
    },
  }),

  ...area("selection", "_lib/board/selection.ts", {
    "selection.constants": {
      input: {},
      kind: "constant",
      output: "{ MIN_SELECTION_SIDE_PX, SELECT_REACH_PX }",
      run: () => ({
        MIN_SELECTION_SIDE_PX: selection.MIN_SELECTION_SIDE_PX,
        SELECT_REACH_PX: selection.SELECT_REACH_PX,
      }),
      symbol: "SELECT_REACH_PX, MIN_SELECTION_SIDE_PX",
    },
    "selection.pressHitsStroke": {
      input: { p: "Point", stroke: "Stroke", zoom: "number" },
      output: "boolean",
      run: (i: In) => selection.pressHitsStroke(i.stroke, i.p, i.zoom),
    },
    "selection.selectHitAt": {
      input: { board: "Board", p: "Point", zoom: "number" },
      output: "string | null (item id)",
      run: (i: In) => selection.selectHitAt(i.board, i.p, i.zoom),
    },
    "selection.segmentMeetsRect": {
      input: { a: "Point", b: "Point", r: "Rect" },
      output: "boolean",
      run: (i: In) => selection.segmentMeetsRect(i.a, i.b, i.r),
    },
    "selection.strokeMeetsRect": {
      input: { rect: "Rect", stroke: "Stroke" },
      output: "boolean",
      run: (i: In) => selection.strokeMeetsRect(i.stroke, i.rect),
    },
    "selection.marqueeSelection": {
      input: { board: "Board", rect: "Rect" },
      output: "string[] (ids: strokes, then texts, then images, each in board order)",
      run: (i: In) => selection.marqueeSelection(i.board, i.rect),
    },
    "selection.rectFromPoints": {
      input: { a: "Point", b: "Point" },
      output: "Rect",
      run: (i: In) => selection.rectFromPoints(i.a, i.b),
    },
    "selection.selectedContent": {
      input: { board: "Board", ids: "string[]" },
      output: "BoardContent",
      run: (i: In) => selection.selectedContent(i.board, i.ids),
    },
    "selection.selectionBounds": {
      input: { board: "Board", ids: "string[]" },
      output: "Rect | null",
      run: (i: In) => selection.selectionBounds(i.board, i.ids),
    },
    "selection.existingIds": {
      input: { board: "Board", ids: "string[]" },
      output: "string[]",
      run: (i: In) => selection.existingIds(i.board, i.ids),
    },
    "selection.moveItems": {
      input: { board: "Board", dx: "number", dy: "number", ids: "string[]" },
      output: "Board",
      run: (i: In) => selection.moveItems(i.board, i.ids, i.dx, i.dy),
    },
    "selection.scaleItems": {
      input: { board: "Board", factor: "number", ids: "string[]", origin: "Point" },
      output: "Board",
      run: (i: In) => selection.scaleItems(i.board, i.ids, i.origin, i.factor),
    },
    "selection.precisionAfterScale": {
      input: { factor: "number", precision: "integer −16…24" },
      notes: "Scaling down by f raises a stroke's precision by the smallest k with 2^k ≥ 1/f, capped at 24 (spec/board-format.md §4.2).",
      output: "integer",
      run: (i: In) => selection.precisionAfterScale(i.precision, i.factor),
    },
    "selection.deleteItems": {
      input: { board: "Board", ids: "string[]" },
      output: "Board",
      run: (i: In) => selection.deleteItems(i.board, i.ids),
    },
    "selection.addContent": {
      input: { board: "Board", content: "BoardContent" },
      output: "Board",
      run: (i: In) => selection.addContent(i.board, i.content),
    },
    "selection.contentIds": {
      input: { content: "BoardContent" },
      output: "string[] (strokes, texts, images)",
      run: (i: In) => selection.contentIds(i.content),
    },
    "selection.cornerScale": {
      input: { corner: "Point", frame: "Rect", minSide: "number", origin: "Point", pointer: "Point" },
      output: "number",
      run: (i: In) => selection.cornerScale(i.origin, i.corner, i.pointer, i.frame, i.minSide),
    },
    "content.strokeSelectionPad": {
      file: "_lib/board/content.ts",
      input: { stroke: "Stroke" },
      output: "number",
      run: (i: In) => content.strokeSelectionPad(i.stroke),
    },
    "content.contentBounds": {
      file: "_lib/board/content.ts",
      input: { content: "BoardContent" },
      output: "Rect | null",
      run: (i: In) => content.contentBounds(i.content),
    },
    "content.translateContent": {
      file: "_lib/board/content.ts",
      input: { content: "BoardContent", dx: "number", dy: "number", freshIds: "boolean" },
      notes:
        "With freshIds, new ids are taken in the order images, strokes, texts (each in list order); in the vectors they are new-1, new-2, ….",
      output: "BoardContent",
      run: (i: In) => withIds(() => content.translateContent(i.content, i.dx, i.dy, i.freshIds)),
    },
    "liveEdit.takeItems": {
      file: "_lib/board/engine/liveEdit.ts",
      input: { board: "Board", from: "Board", ids: "string[]" },
      notes: "`board` with the named items replaced by their versions in `from`; items missing from `from` stay.",
      output: "Board",
      run: (i: In) => takeItems(i.board, i.from, new Set(i.ids)),
    },
  }),

  ...area("fill", "_lib/board/fill.ts", {
    "fill.isFillable": {
      input: { stroke: "Stroke" },
      output: "boolean",
      run: (i: In) => fill.isFillable(i.stroke),
    },
    "fill.pointInPolygonEvenOdd": {
      input: { p: "Point", polygon: "Point[]" },
      output: "boolean",
      run: (i: In) => fill.pointInPolygonEvenOdd(i.p, i.polygon),
    },
    "fill.fillContains": {
      input: { p: "Point", stroke: "Stroke" },
      output: "boolean",
      run: (i: In) => fill.fillContains(i.stroke, i.p),
    },
    "fill.regionArea": {
      input: { geometry: "StrokeGeometry" },
      output: "number",
      run: (i: In) => fill.regionArea(i.geometry),
    },
    "fill.fillTargetAt": {
      input: { board: "Board", p: "Point" },
      notes: "Ties in area: the earlier stroke wins.",
      output: "Stroke | null",
      run: (i: In) => fill.fillTargetAt(i.board, i.p),
    },
    "fill.applyFill": {
      input: { board: "Board", color: "string", p: "Point" },
      output: "{ board: Board, changed: boolean } — changed is false when the same board comes back",
      run: (i: In) => {
        const board = fill.applyFill(i.board, i.p, i.color);
        return { board, changed: board !== i.board };
      },
    },
  }),

  ...area("layers", "_lib/board/layers.ts", {
    "layers.imagesInLayer": {
      input: { images: "BoardImage[]", layer: "ImageLayer" },
      notes: "Sorted by order, ties by id compared as UTF-16 code units (plain string <).",
      output: "BoardImage[]",
      run: (i: In) => layers.imagesInLayer(i.images, i.layer),
    },
    "layers.imagesBackToFront": {
      input: { images: "BoardImage[]" },
      output: "BoardImage[]",
      run: (i: In) => layers.imagesBackToFront(i.images),
    },
    "layers.backOrder": {
      input: { images: "BoardImage[]", layer: "ImageLayer" },
      output: "number",
      run: (i: In) => layers.backOrder(i.images, i.layer),
    },
    "layers.frontOrder": {
      input: { images: "BoardImage[]", layer: "ImageLayer" },
      output: "number",
      run: (i: In) => layers.frontOrder(i.images, i.layer),
    },
    "layers.canMoveLayer": {
      input: { direction: "-1 | 1", id: "string", images: "BoardImage[]" },
      output: "boolean",
      run: (i: In) => layers.canMoveLayer(i.images, i.id, i.direction),
    },
    "layers.moveLayer": {
      input: { direction: "-1 | 1", id: "string", images: "BoardImage[]" },
      output: "BoardImage | null (the moved image)",
      run: (i: In) => layers.moveLayer(i.images, i.id, i.direction),
    },
  }),
];
