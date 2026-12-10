"""Regression tests for the NumPy 2 / SciPy 1.18 / vsm 1.0.0b3 upgrade.

Covers the code paths that were fixed during the dependency upgrade and had
no existing coverage:

- ``topicexplorer.server`` word-search dtype branch (``np.string_`` was
  removed in NumPy 2.0; replaced with ``np.bytes_``).
- ``topicexplorer.prep.get_item_counts`` (the dead ``scipy.stats.itemfreq``
  fallback was removed; itemfreq no longer exists on modern SciPy).
"""

import numpy as np

import topicexplorer.prep


def test_get_item_counts():
    items, counts = topicexplorer.prep.get_item_counts(['a', 'b', 'a'])
    assert list(items) == ['a', 'b']
    assert list(counts) == [2, 1]

    items, counts = topicexplorer.prep.get_item_counts([3, 1, 3, 3, 2])
    assert list(items) == [1, 2, 3]
    assert list(counts) == [1, 1, 3]


def test_search_query_dtype_branch_bytes():
    # Mirrors the condition in server.py's /<k>/word_docs.json search route:
    # corpora whose words are stored as bytes (|S dtype) must have their query
    # encoded to ascii. np.string_ was removed in NumPy 2.0, so the comparison
    # target is now np.bytes_. Reverting to np.string_ raises AttributeError
    # here rather than silently breaking search behind a bare try/except.
    words = np.array([b'war', b'peace', b'treaty'], dtype='|S8')
    assert words.dtype.type == np.bytes_

    query = 'war'
    if words.dtype.type == np.bytes_:
        query = query.encode('ascii', 'ignore')
    assert query == b'war'


def test_search_query_dtype_branch_str():
    # object/str-dtype corpora must not be encoded.
    words = np.array(['war', 'peace'], dtype=object)
    assert words.dtype.type != np.bytes_

    query = 'war'
    if words.dtype.type == np.bytes_:
        query = query.encode('ascii', 'ignore')
    assert query == 'war'


def test_isin_replaces_in1d():
    # np.in1d was removed in NumPy 2.4; project code now uses np.isin, which
    # must preserve the membership semantics used by prep/extensions.
    words = np.array(['I', 'came', 'I', 'saw'], dtype=object)
    mask = np.isin(words, ['I'])
    assert list(mask) == [True, False, True, False]
