// Shows how a new paid-leave request will be booked (from preview_leave_request):
// the Leave Without Pay split past the negative limit, or how far below zero the balance goes.
// "subject" words the sentence: "Your" for the employee, the employee's name for Admin/HR.
export default function LeaveSplitPreview({ preview, subject = "Your" }) {
  if (!preview?.uses_balance) return null;

  const paidDays = Number(preview.paid_days);
  const lwpDays = Number(preview.lwp_days);
  const limit = Number(preview.max_negative_balance);
  const balanceAfter =
    Number(preview.available_balance) - Number(preview.reserved_days) - paidDays;

  let message = null;
  if (lwpDays > 0) {
    message = `${
      paidDays > 0
        ? `${paidDays} day(s) will be paid leave and ${lwpDays} day(s) will be booked as Leave Without Pay`
        : `All ${lwpDays} day(s) will be booked as Leave Without Pay`
    }, because paid leave can only go down to −${limit} days.`;
  } else if (balanceAfter < 0) {
    message = `${subject} paid leave balance will go to ${balanceAfter.toFixed(1)} days (it can go down to −${limit}).`;
  }

  if (!message) return null;

  return (
    <div role="status" style={{ marginTop: 6, fontSize: 13, color: "#9a3412", fontWeight: 750 }}>
      {message}
    </div>
  );
}
