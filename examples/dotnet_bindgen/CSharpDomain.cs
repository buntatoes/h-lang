namespace HlDotNetGen;

public static class MathOps
{
    public static long AddMul(long a, long b, long c)
    {
        return (a + b) * c;
    }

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

    public static bool IsEven(long n)
    {
        return (n % 2) == 0;
    }

    public static long ChecksumUtf8(string text)
    {
        long sum = 0;
        foreach (char ch in text)
        {
            sum += (long)ch;
        }
        return sum;
    }
}
