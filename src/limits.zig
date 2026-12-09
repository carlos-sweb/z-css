//! Hard limits against stack overflow on hostile CSS / DOM callbacks.
pub const MAX_PARSE_DEPTH: u32 = 128;
pub const MAX_SELECTOR_DEPTH: u32 = 64;
pub const MAX_CALC_DEPTH: u32 = 64;
pub const MAX_VAR_DEPTH: u32 = 64;
/// Cap on parent/sibling/descendant walks so a cyclic DOM vtable cannot hang.
pub const MAX_DOM_WALK: u32 = 4096;
