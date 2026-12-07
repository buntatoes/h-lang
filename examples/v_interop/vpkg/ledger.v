module vpkg

pub enum Status as u8 {
	ok   = 1
	warn = 2
	fail = 3
}

pub struct Packet {
pub mut:
	tag    Status
	coeffs [4]f64
	label  string
}

pub fn (mut p Packet) scale(k f64) f64 {
	mut total := f64(0.0)
	for i in 0 .. 4 {
		p.coeffs[i] *= k
		total += p.coeffs[i]
	}
	return total
}

pub fn (p Packet) sum_coeffs() f64 {
	return p.coeffs[0] + p.coeffs[1] + p.coeffs[2] + p.coeffs[3]
}

pub fn apply_callback(a i64, b i64, cb fn (i64, i64) i64) i64 {
	return cb(a, b)
}

pub fn maybe_div(a i64, b i64) ?i64 {
	if b == 0 {
		return none
	}
	return a / b
}

pub fn checked_div(a i64, b i64) !f64 {
	if b == 0 {
		return error('divide by zero')
	}
	return f64(a) / f64(b)
}

pub fn validate_pos(x i64) ! {
	if x < 0 {
		return error('negative value')
	}
}

pub fn make_scores() map[string]i64 {
	mut m := map[string]i64{}
	m['alpha'] = 10
	m['beta'] = 25
	m['gamma'] = 7
	m.delete('gamma')
	return m
}

pub fn make_labels() map[string]string {
	return {
		'lang': 'H+V'
		'mode': 'gc'
	}
}

pub fn format_tag(a string, b string) string {
	return '${a}:${b}'
}

pub fn double_in_place(mut xs []i64) i64 {
	/* block comment with { brace } */
	mut sum := i64(0)
	for i in 0 .. xs.len {
		xs[i] *= 2
		sum += xs[i]
	}
	return sum
}

pub fn tail_slice() []i64 {
	arr := [i64(10), 20, 30, 40]
	return arr[2..4]
}

pub fn opt_param_val(val i64) ?i64 {
	if val < 0 {
		return none
	}
	return val + 1
}
