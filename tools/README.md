# tools/

`gen_ecc.py` generates and independently verifies the SECDED(39,32) constants
used in `rtl/ecc_secded.v` and `tb/ecc_ref.vh`.

Run (stdlib only, no packages):

    python3 -I tools/gen_ecc.py

It prints the six check-bit masks and asserts that all 39 single-bit patterns
correct the original data and all 741 double-bit patterns are detected. This is
a design-time check only; the delivered testbenches are self-contained and do
not run Python.
