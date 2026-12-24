using System;
using Acme.Tools;
using Acme.Util;
using static Acme.Util.MathUtil;
using T = Acme.Util.Text;

namespace Acme.App;

public partial class Program
{
    public void Run(Config cfg)
    {
        Helper();
        Strings.Join();
        T.Trim();
        Twice(2);
        Config.Load();
        Hammer.Hit();
        new Config();
        FromOtherPart();
        Root.Ping();
        // Not resolved: a value's type, the base class, a name nothing declares, a name two
        // usings both offer, a delegate parameter and a library.
        cfg.Apply();
        base.ToString();
        Unknown();
        Clock.Now();
        Console.WriteLine();
    }

    public void Other()
    {
        this.Helper();
    }

    public void Shadow(Action Helper)
    {
        Helper();
    }

    private void Helper()
    {
    }
}
