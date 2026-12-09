#!/usr/bin/env python3
"""Lossless native Verilator databases: shared raw skeleton plus all counters.

Every raw line, metadata field, zero counter, counter order, and line ending is
retained. Only decimal counters are factored out of an otherwise byte-identical
skeleton. The raw SHA256 is checked after decoding, independently of the encoded
file hashes. No coverage-type filtering is used by this archive format.
"""
from __future__ import annotations
import gzip
import hashlib
import json
from pathlib import Path
import re
import struct
import zlib

COUNTER = re.compile(rb"(?m)^(C '[^\n]*' )([0-9]+)(\r?$)")
MAGIC = b'CPU14COV1\0'
_TEMPLATE_CACHE = {}


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def factor(raw: bytes) -> tuple[bytes,list[int]]:
    values=[]
    def take(m):
        digits=m[2]
        value=int(digits)
        if str(value).encode()!=digits or value>0xffffffffffffffff:
            raise ValueError('noncanonical or oversized native counter')
        values.append(value)
        return m[1]+b'0'+m[3]
    skeleton=COUNTER.sub(take,raw)
    if not values or raw.count(b"\nC '")+int(raw.startswith(b"C '"))!=len(values):
        raise ValueError('missing or unrecognized native coverage records')
    return skeleton,values


def reconstruct(skeleton: bytes,values: list[int]) -> bytes:
    pos=0
    def put(m):
        nonlocal pos
        if pos>=len(values) or m[2]!=b'0':
            raise ValueError('coverage skeleton/counter mismatch')
        value=values[pos];pos+=1
        if not isinstance(value,int) or not 0<=value<=0xffffffffffffffff:
            raise ValueError('invalid native counter')
        return m[1]+str(value).encode()+m[3]
    raw=COUNTER.sub(put,skeleton)
    if pos!=len(values):raise ValueError('extra native counters')
    return raw


def encode_counts(values: list[int]) -> bytes:
    return MAGIC+len(values).to_bytes(8,'little')+zlib.compress(struct.pack('<'+'Q'*len(values),*values),9)


def decode_counts(encoded: bytes) -> list[int]:
    if not encoded.startswith(MAGIC) or len(encoded)<len(MAGIC)+8:raise ValueError('bad counter archive header')
    n=int.from_bytes(encoded[len(MAGIC):len(MAGIC)+8],'little')
    if n>20_000_000:raise ValueError('unbounded counter count')
    stream=zlib.decompressobj()
    raw=stream.decompress(encoded[len(MAGIC)+8:],8*n+1)
    if len(raw)!=8*n or stream.unused_data or stream.unconsumed_tail or not stream.eof:
        raise ValueError('counter archive has wrong length, trailing data, or is truncated')
    return list(struct.unpack('<'+'Q'*n,raw))


def save(raw: bytes,directory: Path,name: str) -> dict:
    skeleton,values=factor(raw)
    key=digest(skeleton)
    template=directory/'templates'/(key+'.dat.gz')
    template.parent.mkdir(parents=True,exist_ok=True)
    if key in _TEMPLATE_CACHE:
        compressed=_TEMPLATE_CACHE[key]
        if not template.exists():template.write_bytes(compressed)
    elif template.exists():
        compressed=template.read_bytes()
        if gzip.decompress(compressed)!=skeleton:raise ValueError('coverage template collision')
        _TEMPLATE_CACHE[key]=compressed
    else:
        compressed=gzip.compress(skeleton,compresslevel=9,mtime=0)
        template.write_bytes(compressed);_TEMPLATE_CACHE[key]=compressed
    encoded=encode_counts(values)
    counters=directory/'counters'/(name+'.counters.z')
    counters.parent.mkdir(parents=True,exist_ok=True)
    counters.write_bytes(encoded)
    if reconstruct(skeleton,decode_counts(encoded))!=raw:raise ValueError('coverage losslessness failure')
    return {'format':'native-verilator-all-counters-v1','template':str(template),
            'template_sha256':digest(compressed),'skeleton_sha256':key,
            'counters':str(counters),'counters_sha256':digest(encoded),
            'raw_sha256':digest(raw),'raw_bytes':len(raw),'counter_count':len(values),
            'zero_counters':sum(v==0 for v in values)}


def load(record: dict,root: Path) -> tuple[bytes,list[int]]:
    def path(key):
        p=Path(record[key]);return p if p.is_absolute() else root/p
    encoded=path('counters').read_bytes();compressed=path('template').read_bytes()
    if digest(encoded)!=record['counters_sha256'] or digest(compressed)!=record['template_sha256']:
        raise ValueError('encoded native coverage hash mismatch')
    skeleton=gzip.decompress(compressed)
    if digest(skeleton)!=record['skeleton_sha256']:raise ValueError('native skeleton hash mismatch')
    values=decode_counts(encoded)
    if len(values)!=record['counter_count'] or sum(v==0 for v in values)!=record['zero_counters']:
        raise ValueError('native counter inventory mismatch')
    raw=reconstruct(skeleton,values)
    if len(raw)!=record['raw_bytes'] or digest(raw)!=record['raw_sha256']:
        raise ValueError('reconstructed raw native database hash mismatch')
    return skeleton,values


def functional_index(skeleton: bytes,sources: set[str],root: Path) -> dict[str,dict[str,int]]:
    out={k:{} for k in ('ordinary','ignore','illegal')}
    for index,m in enumerate(COUNTER.finditer(skeleton)):
        key=m[1][3:-2].decode()
        details=dict(p.split('\x02',1) for p in key.split('\x01') if '\x02' in p)
        source=Path(details.get('f',''))
        if source.is_absolute():
            try:filename=source.relative_to(root).as_posix()
            except ValueError:filename=source.as_posix()
        else:filename=source.as_posix()
        if details.get('t')!='covergroup' or filename not in sources:continue
        kind=details.get('Bt','ordinary');name=filename+'::'+details.get('h','')
        if kind not in out or not details.get('h') or name in out[kind]:
            raise ValueError('invalid/duplicate native functional bin')
        out[kind][name]=index
    if not out['ordinary']:raise ValueError('no native functional bins')
    return out


def functional_counts(index: dict,values: list[int]) -> dict:
    out={k:{n:values[i] for n,i in rows.items()} for k,rows in index.items()}
    if any(out['illegal'].values()):raise ValueError('positive native database hit illegal bin')
    return out
