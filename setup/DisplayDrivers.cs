using System.Runtime.InteropServices;

namespace EnemyDirector.Setup;

public sealed record DriverOffer(string Id, string Title, uint Vendor, uint Device);

public static class DisplayDrivers
{
    public static bool Matches(string driverClass, string hardwareId, Adapter adapter)
    {
        if (!string.Equals(driverClass,"Display",StringComparison.OrdinalIgnoreCase)) return false;
        var key = $@"PCI\VEN_{adapter.VendorId:X4}&DEV_{adapter.DeviceId:X4}";
        return hardwareId.Equals(key,StringComparison.OrdinalIgnoreCase) ||
               hardwareId.StartsWith(key+"&",StringComparison.OrdinalIgnoreCase);
    }

    private static dynamic Create(string id) =>
        Activator.CreateInstance(Type.GetTypeFromProgID(id,true)!) ?? throw new IOException("Windows Update is unavailable.");

    private static List<(DriverOffer Offer, object Update)> Applicable(dynamic session, IReadOnlyList<Adapter> adapters)
    {
        dynamic search = session.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Driver' and IsHidden=0");
        if ((int)search.ResultCode != 2) throw new IOException("Windows Update could not finish searching for drivers.");
        var result = new List<(DriverOffer,object)>();
        for (int i=0;i<(int)search.Updates.Count;i++)
        {
            dynamic item = search.Updates.Item(i);
            string id = item.DriverHardwareID;
            foreach (var gpu in adapters)
            {
                if (!Matches((string)item.DriverClass,id,gpu)) continue;
                result.Add((new DriverOffer((string)item.Identity.UpdateID,(string)item.Title,gpu.VendorId,gpu.DeviceId),item));
                break;
            }
        }
        return result;
    }

    public static List<DriverOffer> Search(IReadOnlyList<Adapter> devices)
    {
        dynamic session = Create("Microsoft.Update.Session");
        session.ClientApplicationID = "AI Enemy Director Setup";
        List<(DriverOffer Offer,object Update)> matches = Applicable((object)session,devices);
        return matches.Select(x=>x.Offer).ToList();
    }

}
