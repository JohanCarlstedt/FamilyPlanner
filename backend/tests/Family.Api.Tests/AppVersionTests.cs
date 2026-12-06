using System.Net;
using System.Net.Http.Json;
using Family.Api.Endpoints;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.Configuration;

namespace Family.Api.Tests;

/// <summary>
/// The latest builds the apps are told about (docs/releasing.md), from the
/// server's configuration, which the release scripts write after each
/// upload. Asked by every installed app, signed in or not.
/// </summary>
public class AppVersionTests : IClassFixture<WebApplicationFactory<Program>>
{
    private readonly WebApplicationFactory<Program> _factory;

    public AppVersionTests(WebApplicationFactory<Program> factory) =>
        _factory = factory.WithWebHostBuilder(b => b
            .UseSetting("Database:ApplyMigrations", "false")
            .UseSetting("App:Latest:IosBuild", "47")
            .UseSetting("App:Latest:IosVersion", "0.9.0")
            .UseSetting("App:Latest:AndroidBuild", "46"));

    private static IConfiguration Config(params (string Key, string? Value)[] values) =>
        new ConfigurationBuilder()
            .AddInMemoryCollection(values.Select(v => new KeyValuePair<string, string?>(v.Key, v.Value)))
            .Build();

    [Fact]
    public void Builds_and_versions_come_from_configuration_per_platform()
    {
        var version = AppVersionEndpoints.FromConfiguration(Config(
            ("App:Latest:IosBuild", "47"),
            ("App:Latest:IosVersion", " 0.9.0 "),
            ("App:Min:IosBuild", "40"),
            ("App:Latest:AndroidBuild", "46"),
            ("App:Latest:AndroidVersion", "0.8.0")));

        Assert.Equal(47, version.Ios.LatestBuild);
        Assert.Equal("0.9.0", version.Ios.LatestVersion);
        Assert.Equal(40, version.Ios.MinBuild);
        Assert.Equal(46, version.Android.LatestBuild);
        Assert.Equal("0.8.0", version.Android.LatestVersion);
        Assert.Null(version.Android.MinBuild);
    }

    [Fact]
    public void Nothing_configured_means_nothing_announced_but_the_links_still_lead_somewhere()
    {
        var version = AppVersionEndpoints.FromConfiguration(Config(
            ("App:Latest:IosBuild", ""),
            ("App:Latest:AndroidBuild", "not a number"),
            ("App:Min:AndroidBuild", "0")));

        Assert.Null(version.Ios.LatestBuild);
        Assert.Null(version.Android.LatestBuild);
        Assert.Null(version.Android.MinBuild);
        Assert.Equal(AppVersionEndpoints.DefaultIosUrl, version.Ios.Url);
        Assert.Equal(AppVersionEndpoints.DefaultIosFallbackUrl, version.Ios.FallbackUrl);
        Assert.Equal(AppVersionEndpoints.DefaultAndroidUrl, version.Android.Url);
    }

    [Fact]
    public async Task Answers_without_a_device_signature()
    {
        using var client = _factory.CreateClient();
        using var response = await client.GetAsync("/v1/app/version");

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var body = await response.Content.ReadFromJsonAsync<AppVersionDto>();
        Assert.Equal(47, body!.Ios.LatestBuild);
        Assert.Equal("0.9.0", body.Ios.LatestVersion);
        Assert.Equal(46, body.Android.LatestBuild);
    }
}
