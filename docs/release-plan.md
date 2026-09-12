# 0.1.0 continuation

The 0.14.6 core release removes the demonstrated post-commit blocker. Keep
core and JS untouched and continue the registered-machine design, using the
published gems by default rather than a sibling checkout.

TDD scenarios, in order:

1. The standalone package declares its name, version, and released runtime dependencies.
2. Inline and emitted callbacks work with the stock transition schema, without `from_state`.
3. Public registration builds an authorized machine; missing/mismatched registration and parents fail clearly.
4. Initial transitions persist once and continue normal +10 history.
5. Callback nesting cannot reuse an already-consumed transition write.
6. Adapter contract behavior, including metadata and history reloads, has explicit tests and documented differences from upstream shared examples.
7. Installation leaves authorization denied unless the application provides policies.
8. The gem loads outside this workspace and the complete suite passes against the released core on all three databases.

Reconstruction still does not preserve the original observer, unsaved parent
attributes, request-local state, or ambient synchronous transactions. Those
are documented restrictions, not new core feature requests. Do not publish or
claim full drop-in compatibility during this continuation.
