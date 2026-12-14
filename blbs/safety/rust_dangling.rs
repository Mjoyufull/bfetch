fn dangling() -> &'static u8 {
    let local = 42;
    &local
}

fn main() {
    println!("{}", dangling());
}
