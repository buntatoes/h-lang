module main

#flag -I @VMODROOT
#flag @VMODROOT/hlib.o
#include "hlib.h"

struct C.PairSum {
	sum  i64
	prod i64
}

fn C.h_compute_pair(a i64, b i64) C.PairSum

fn main() {
	res := C.h_compute_pair(6, 7)
	println('from H: sum=${res.sum} prod=${res.prod}')
	if res.sum != 13 || res.prod != 42 {
		exit(1)
	}
}
