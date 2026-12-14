fn main() {
    let bytes = vec![42u8];
    let moved = bytes;
    println!("{}", bytes.len());
    drop(moved);
}
