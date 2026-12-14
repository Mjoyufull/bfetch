use std::cell::Cell;
use std::rc::Rc;

fn main() {
    let shared = Rc::new(Cell::new(42));
    let other = Rc::clone(&shared);
    let writer = std::thread::spawn(move || other.set(17));
    shared.set(9);
    writer.join().unwrap();
}
