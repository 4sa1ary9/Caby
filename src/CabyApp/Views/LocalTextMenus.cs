using Avalonia.Controls;

namespace CabyApp.Views;

internal static class LocalTextMenus
{
    public static void Attach(TextBox editor)
    {
        var undo = Item("撤销", editor.Undo);
        var redo = Item("重做", editor.Redo);
        var cut = Item("剪切", editor.Cut);
        var copy = Item("复制", editor.Copy);
        var paste = Item("粘贴", editor.Paste);
        var select = Item("全选", editor.SelectAll);
        var menu = new ContextMenu
        {
            ItemsSource = new Control[] { undo, redo, new Separator(), cut, copy, paste, select }
        };
        menu.Opening += (_, _) =>
        {
            undo.IsEnabled = editor.CanUndo;
            redo.IsEnabled = editor.CanRedo;
            cut.IsEnabled = editor.CanCut;
            copy.IsEnabled = editor.CanCopy;
            paste.IsEnabled = editor.CanPaste;
            select.IsEnabled = !string.IsNullOrEmpty(editor.Text);
        };
        editor.ContextMenu = menu;
    }

    public static void Attach(SelectableTextBlock text)
    {
        var copy = Item("复制", text.Copy);
        var menu = new ContextMenu { ItemsSource = new[] { copy, Item("全选", text.SelectAll) } };
        menu.Opening += (_, _) => copy.IsEnabled = !string.IsNullOrEmpty(text.SelectedText);
        text.ContextMenu = menu;
    }

    private static MenuItem Item(string title, Action action)
    {
        var item = new MenuItem { Header = title };
        item.Click += (_, _) => action();
        return item;
    }
}
