using EnemyDirector.Shared;

namespace EnemyDirector.Setup;

internal static class ProjectNoticeForm
{
    internal static bool Review(string data)
    {
        if (ProjectNotice.Acknowledged(data)) return true;
        using var form = new Form
        {
            Text = "AI Enemy Director | Before you host", StartPosition = FormStartPosition.CenterScreen,
            AutoScaleMode = AutoScaleMode.Dpi, ClientSize = new Size(670, 470), MinimumSize = new Size(500, 320)
        };
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(14), ColumnCount = 1, RowCount = 2 };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        form.Controls.Add(layout);
        layout.Controls.Add(new TextBox
        {
            AccessibleName = "Windows host notice", Dock = DockStyle.Fill, Multiline = true,
            ReadOnly = true, ScrollBars = ScrollBars.Vertical, Text = ProjectNotice.Text.ReplaceLineEndings(Environment.NewLine)
        }, 0, 0);
        var actions = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, Padding = new Padding(0, 6, 0, 0) };
        var proceed = new Button { AutoSize = true, Text = "I understand and want to continue", DialogResult = DialogResult.OK };
        var exit = new Button { AutoSize = true, Text = "Exit setup", DialogResult = DialogResult.Cancel };
        actions.Controls.AddRange([proceed, exit]);
        layout.Controls.Add(actions, 0, 1);
        form.CancelButton = exit;
        form.ActiveControl = exit;
        if (form.ShowDialog() != DialogResult.OK) return false;
        ProjectNotice.Acknowledge(data);
        return true;
    }
}
