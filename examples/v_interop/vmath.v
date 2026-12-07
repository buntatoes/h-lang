module vmath

pub struct Vec2 {
pub:
	x f64
	y f64
}

pub enum OpKind {
	add = 0
	mul = 1
}

@[export: 'vmath_apply']
pub fn apply(a i64, b i64, op OpKind) i64 {
	if op == .mul {
		return a * b
	}
	return a + b
}

@[export: 'vmath_vec_dot']
pub fn vec_dot(a &Vec2, b &Vec2) f64 {
	return a.x * b.x + a.y * b.y
}

@[export: 'vmath_str_len']
pub fn str_len(s string) int {
	return s.len
}

@[export: 'vmath_greeting']
pub fn greeting() string {
	return 'hello from V'
}

@[export: 'vmath_sum_i64']
pub fn sum_i64(xs []i64) i64 {
	mut total := i64(0)
	for x in xs {
		total += x
	}
	return total
}
