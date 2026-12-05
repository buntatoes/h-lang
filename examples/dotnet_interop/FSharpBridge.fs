namespace HlFSharp

open System.Runtime.InteropServices
open Microsoft.FSharp.NativeInterop

#nowarn "9"

type Shape =
    | Circle of radius: double
    | Rect of width: double * height: double

[<Struct; StructLayout(LayoutKind.Sequential)>]
type FsShape =
    val mutable Tag: int32
    val mutable A: double
    val mutable B: double
    new(tag: int32, a: double, b: double) = { Tag = tag; A = a; B = b }

type MakeCircleFn = delegate of double * nativeptr<FsShape> -> unit
type MakeRectFn = delegate of double * double * nativeptr<FsShape> -> unit
type ShapeAreaFn = delegate of nativeptr<FsShape> -> double

type Bridge =
    static member private ToC (s: Shape) : FsShape =
        match s with
        | Circle r -> FsShape(0, r, 0.0)
        | Rect (w, h) -> FsShape(1, w, h)

    static member private FromC (raw: FsShape) : Shape =
        match raw.Tag with
        | 0 -> Circle raw.A
        | _ -> Rect (raw.A, raw.B)

    static member MakeCircle(r: double, outPtr: nativeptr<FsShape>) : unit =
        let projected = Bridge.ToC (Circle r)
        NativePtr.write outPtr projected

    static member MakeRect(w: double, h: double, outPtr: nativeptr<FsShape>) : unit =
        let projected = Bridge.ToC (Rect (w, h))
        NativePtr.write outPtr projected

    static member ShapeArea(inPtr: nativeptr<FsShape>) : double =
        let s = Bridge.FromC (NativePtr.read inPtr)
        match s with
        | Circle r -> 3.0 * r * r
        | Rect (w, h) -> w * h
