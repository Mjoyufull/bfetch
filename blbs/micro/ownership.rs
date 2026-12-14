#![forbid(unsafe_code)]

use std::hint::black_box;

#[inline(never)]
fn borrowed(bytes: &[u8]) -> u64 {
    bytes.iter().map(|&byte| u64::from(byte)).sum()
}

#[inline(never)]
fn owned(mut bytes: Vec<u8>) -> Vec<u8> {
    bytes.push(b'x');
    bytes
}

fn main() {
    let mut args = std::env::args().skip(1);
    let mode = args.next().expect("workload name");
    let iterations: u64 = args.next().expect("iteration count").parse().unwrap();
    let mut total = 0u64;
    for i in 0..iterations {
        let size = (black_box(i) % 32 + 1) as usize;
        total += match mode.as_str() {
            "borrow" => {
                let bytes = [b'a'; 32];
                borrowed(black_box(&bytes[..size]))
            }
            "owned" => {
                let mut bytes = Vec::with_capacity(1);
                for _ in 0..size {
                    bytes.push(b'a');
                }
                let bytes = owned(black_box(bytes));
                borrowed(&bytes)
            }
            "bytes" => {
                let mut bytes = Vec::with_capacity(size);
                for _ in 0..size {
                    bytes.push(b'a');
                }
                borrowed(black_box(&bytes))
            }
            "text" => {
                let mut text = String::with_capacity(size);
                for _ in 0..size {
                    text.push('a');
                }
                let text = black_box(text);
                let copy = text.clone();
                borrowed(black_box(copy.as_bytes()))
            }
            _ => panic!("unknown workload"),
        };
    }
    println!("{total}");
}
