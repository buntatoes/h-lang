using System;
using System.Runtime.InteropServices;

namespace HlDotNet;

public static class MathOps
{
    [UnmanagedCallersOnly]
    public static long AddMul(long a, long b, long c)
    {
        return (a + b) * c;
    }

    [UnmanagedCallersOnly]
    public static long Fib(long n)
    {
        if (n <= 1) return n;
        long a = 0, b = 1;
        for (long i = 2; i <= n; i++)
        {
            long t = a + b;
            a = b;
            b = t;
        }
        return b;
    }
}
