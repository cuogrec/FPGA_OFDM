"""Run sim/gen_vectors.py UNCHANGED (exec in a private namespace) so the XSim flow
uses exactly the same stimulus as the Icarus flow, and also get the intermediate
arrays (24-bit ADC samples before the DDC, Python DDC baseband, TX bits)."""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..', '..'))
GEN = os.path.join(ROOT, 'sim', 'gen_vectors.py')
MODEL = os.path.join(ROOT, 'model')


def run_gen(outdir, seed=1, snr=30.0, ppm=40.0, nfr=2, gap=400, tone='none', ltf_rep=0, fade=0):
    os.makedirs(outdir, exist_ok=True)
    if MODEL not in sys.path:
        sys.path.insert(0, MODEL)
    argv_save, cwd_save = sys.argv, os.getcwd()
    sys.argv = [GEN, str(seed), str(snr), str(ppm), str(tone), str(gap), str(nfr), str(ltf_rep), str(fade)]
    ns = {'__name__': '__gen_vectors__', '__file__': GEN}
    try:
        os.chdir(outdir)
        with open(GEN) as fh:
            code = compile(fh.read(), GEN, 'exec')
        exec(code, ns)
    finally:
        os.chdir(cwd_save); sys.argv = argv_save
    return ns
