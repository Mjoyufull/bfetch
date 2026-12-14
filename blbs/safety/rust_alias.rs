fn main() {
    let mut byte = 42u8;
    let read = &byte;
    let write = &mut byte;
    *write += 1;
    println!("{read}");
}
