import { useLayoutEffect } from "react";

// For a table inside an element with class "stack-table": on phones each row stacks into a
// card (see index.css), and each cell shows its column name above its value. This copies the
// column names onto the cells as data-label after every render.
export function useStackTableLabels(ref, headers) {
  useLayoutEffect(() => {
    ref.current?.querySelectorAll("tbody tr").forEach((row) => {
      [...row.children].forEach((cell, index) => {
        if (cell.colSpan > 1) return;
        cell.dataset.label = headers[index] || "";
      });
    });
  });
}
