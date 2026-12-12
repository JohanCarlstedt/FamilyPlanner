using System.Globalization;

namespace Family.Api.Endpoints;

public sealed record IosVersionDto(int? LatestBuild, string? LatestVersion, int? MinBuild, string Url, string FallbackUrl);

public sealed record AndroidVersionDto(int? LatestBuild, string? LatestVersion, int? MinBuild, string Url);

/// <summary>The answer to <c>GET /v1/app/version</c>.</summary>
public sealed record AppVersionDto(IosVersionDto Ios, AndroidVersionDto Android);

/// <summary>
/// The latest builds of the app (docs/releasing.md), from the configuration
/// <c>App:*</c>. <c>scripts/ios-testflight.sh</c> and
/// <c>scripts/play-release.sh</c> write them into the server's
/// <c>infra/.env</c> right after an upload succeeds, so a build is announced
/// only once it can be installed. The app says "New version" and opens
/// TestFlight or Google Play; a build below the minimum is told it must
/// update. Build numbers and links only: nothing about any family, so this
/// sits outside invariant 1. An empty or missing number becomes null.
/// </summary>
public static class AppVersionEndpoints
{
    public const string Path = "/v1/app/version";
    public const string DefaultIosUrl = "itms-beta://beta.itunes.apple.com/v1/app/6814129348";
    public const string DefaultIosFallbackUrl = "https://testflight.apple.com/";
    public const string DefaultAndroidUrl = "https://play.google.com/store/apps/details?id=io.github.johancarlstedt.family";

    public static AppVersionDto FromConfiguration(IConfiguration config)
    {
        ArgumentNullException.ThrowIfNull(config);
        return new(
            new IosVersionDto(
                Build(config["App:Latest:IosBuild"]),
                Text(config["App:Latest:IosVersion"]),
                Build(config["App:Min:IosBuild"]),
                Text(config["App:Ios:Url"]) ?? DefaultIosUrl,
                Text(config["App:Ios:FallbackUrl"]) ?? DefaultIosFallbackUrl),
            new AndroidVersionDto(
                Build(config["App:Latest:AndroidBuild"]),
                Text(config["App:Latest:AndroidVersion"]),
                Build(config["App:Min:AndroidBuild"]),
                Text(config["App:Android:Url"]) ?? DefaultAndroidUrl));
    }

    /// <summary>
    /// Anonymous (in <c>DeviceAuthMiddleware.Anonymous</c>): a phone that has
    /// not paired yet, or was removed, still needs to hear about a fix.
    /// Under the same per-address limit as everything else.
    /// </summary>
    public static void MapAppVersion(this IEndpointRouteBuilder app) =>
        app.MapGet(Path, (IConfiguration config) => Results.Ok(FromConfiguration(config)));

    private static int? Build(string? text) =>
        int.TryParse(text?.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var n) && n > 0 ? n : null;

    private static string? Text(string? text) => string.IsNullOrWhiteSpace(text) ? null : text.Trim();
}
