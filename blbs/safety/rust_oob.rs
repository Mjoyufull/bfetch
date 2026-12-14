fn main() {
    let offset: usize = std::env::args().nth(1).unwrap().parse().unwrap();
    let cells = [42];
    assert_eq!(cells[offset], 42);
}
