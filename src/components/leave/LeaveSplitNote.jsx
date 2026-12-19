// Shown on leave requests that were split into paid leave and Leave Without Pay because the
// paid balance would have gone below the allowed negative limit.
export default function LeaveSplitNote({ request }) {
  if (!request?.split_group_id) return null;

  return (
    <div
      title="Paid leave can go down to -5 days; the days beyond that were booked as Leave Without Pay in a separate request."
      style={{ marginTop: 4, color: "#b45309", fontSize: 11, fontWeight: 750 }}
    >
      Part of a request split into paid leave and Leave Without Pay
    </div>
  );
}
