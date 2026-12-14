fn main() {
    let addend: u8 = std::env::args().nth(1).unwrap().parse().unwrap();
    let result = u8::MAX + addend;
    assert_eq!(result, u8::MAX);
}
