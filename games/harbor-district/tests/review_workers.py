"""One Harbor full-city review per 8 GiB RAM; explicit larger-host opt-in only.

The native executable takes its own per-process advisory permit, covering
independent wrappers and direct invocations. Keep this budget in sync with
Review.m, where the hard safety cap also applies to an oversized override.
"""
import os,re

_WORKER_BYTES=8*1024**3

def physical_memory():
    try:
        return os.sysconf('SC_PAGE_SIZE')*os.sysconf('SC_PHYS_PAGES')
    except (OSError,ValueError):
        return 0

def review_worker_count(limit):
    if limit<1:
        raise ValueError('review worker upper limit must be positive')
    requested=os.environ.get('HARBOR_REVIEW_JOBS','1')
    if not re.fullmatch(r'[1-9][0-9]*',requested) or int(requested)>=2**64:
        raise ValueError('HARBOR_REVIEW_JOBS must be a positive integer')
    capacity=max(1,physical_memory()//_WORKER_BYTES)
    return min(limit,capacity,int(requested))
