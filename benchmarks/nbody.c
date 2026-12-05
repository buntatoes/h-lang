#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>

typedef struct { double x, y, z; } Vec3;
typedef struct { Vec3 pos, vel; double mass; } Body;

static inline Vec3 vadd(Vec3 a, Vec3 b) { return (Vec3){a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 vsub(Vec3 a, Vec3 b) { return (Vec3){a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 vmul(Vec3 a, double s) { return (Vec3){a.x * s, a.y * s, a.z * s}; }
static inline double vnorm2(Vec3 a) { return a.x * a.x + a.y * a.y + a.z * a.z; }

static void advance(Body *bodies, size_t n, double dt) {
    for (size_t i = 0; i < n; i++) {
        Body bi = bodies[i];
        for (size_t j = i + 1; j < n; j++) {
            Body bj = bodies[j];
            Vec3 d = vsub(bi.pos, bj.pos);
            double dist2 = vnorm2(d);
            double dist = sqrt(dist2);
            double mag = dt / (dist2 * dist);
            bi.vel = vsub(bi.vel, vmul(d, bj.mass * mag));
            bj.vel = vadd(bj.vel, vmul(d, bi.mass * mag));
            bodies[j] = bj;
        }
        bodies[i] = bi;
    }
    for (size_t i = 0; i < n; i++) {
        bodies[i].pos = vadd(bodies[i].pos, vmul(bodies[i].vel, dt));
    }
}

static double energy(Body *bodies, size_t n) {
    double e = 0.0;
    for (size_t i = 0; i < n; i++) {
        e += 0.5 * bodies[i].mass * vnorm2(bodies[i].vel);
        for (size_t j = i + 1; j < n; j++) {
            Vec3 d = vsub(bodies[i].pos, bodies[j].pos);
            e -= (bodies[i].mass * bodies[j].mass) / sqrt(vnorm2(d));
        }
    }
    return e;
}

int main(void) {
    const double pi = 3.141592653589793;
    const double solar = 4.0 * pi * pi;
    const double days = 365.24;
    Body bs[5] = {
        {{0, 0, 0}, {0, 0, 0}, solar},
        {{4.8414314424647209, -1.16032004402742839, -0.103622044471123109},
         {0.00166007664274403694 * days, 0.00769901118419740425 * days, -0.0000690460016972063023 * days},
         0.000954791938424326609 * solar},
        {{8.34336671824457987, 4.12479856412430479, -0.403523417114321381},
         {-0.00276742510726862411 * days, 0.00499852801234917238 * days, 0.0000230417297573763929 * days},
         0.000285885980666130812 * solar},
        {{12.894369562139131, -15.1111514016986312, -0.223307578892655734},
         {0.00296460137564761618 * days, 0.0023784717395948095 * days, -0.0000296589568540237556 * days},
         0.0000436624404335156298 * solar},
        {{15.3796971148509165, -25.9193146099879641, 0.179258772950371181},
         {0.00268067772490389322 * days, 0.00162824170038242295 * days, -0.000095159225451971587 * days},
         0.0000515138902046611451 * solar},
    };
    Vec3 p = {0, 0, 0};
    for (int i = 0; i < 5; i++) p = vadd(p, vmul(bs[i].vel, bs[i].mass));
    bs[0].vel = vmul(p, -1.0 / solar);

    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    for (int64_t s = 0; s < 2000000; s++) advance(bs, 5, 0.01);
    double e = energy(bs, 5);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    double ms = ((t1.tv_sec - t0.tv_sec) * 1e9 + (t1.tv_nsec - t0.tv_nsec)) / 1e6;
    printf("C nbody(2M): energy=%.9f time_ms=%.3f\n", e, ms);
    return 0;
}
