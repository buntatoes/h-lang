namespace HlFSharpGen

type Shape =
    | Circle of radius: double
    | Rect of width: double * height: double
    | Point

module Domain =
    let makeCircle (r: double) : Shape =
        Circle r

    let makeRect (w: double) (h: double) : Shape =
        Rect (w, h)

    let makePoint () : Shape =
        Point

    let scaleShape (s: Shape) (factor: double) : Shape =
        match s with
        | Circle r -> Circle (r * factor)
        | Rect (w, h) -> Rect (w * factor, h * factor)
        | Point -> Point

    let shapeArea (s: Shape) : double =
        match s with
        | Circle r -> 3.0 * r * r
        | Rect (w, h) -> w * h
        | Point -> 0.0
