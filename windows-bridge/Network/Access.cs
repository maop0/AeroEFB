using System.Net;

namespace AeroEFB;

static class Access
{
    public static void Protect(WebApplication app, Pairing? pairing)
    {
        app.Use(async (ctx, next) =>
        {
            var req = ctx.Request;
            var headers = ctx.Response.Headers;
            headers.CacheControl = "no-store";
            headers.ContentSecurityPolicy = "default-src 'self'; frame-ancestors 'none'; worker-src 'self' blob:; " +
                "img-src 'self' data: blob: https://tiles.openfreemap.org; " +
                "connect-src 'self' ws://127.0.0.1:* ws://localhost:* https://tiles.openfreemap.org";
            if (!req.IsHttps)
            {
                if (ctx.Connection.RemoteIpAddress is not { } remote || !IPAddress.IsLoopback(remote) ||
                    req.Host.Host is not ("localhost" or "127.0.0.1") ||
                    (req.Headers.Origin.Count > 0 && req.Headers.Origin != $"http://{req.Host}"))
                {
                    ctx.Response.StatusCode = 403;
                    return;
                }
            }
            else if (pairing == null || ctx.Connection.RemoteIpAddress is not { } peer || !Options.Private(peer))
            {
                ctx.Response.StatusCode = 401;
                return;
            }
            else if (req.Path == "/api/v1/connect" && HttpMethods.IsPost(req.Method)
                && !req.Headers.ContainsKey("Origin") && req.Headers["X-AeroEFB"] == "connect"
                && pairing.Approve is { } approve)
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ctx.RequestAborted,
                    app.Lifetime.ApplicationStopping);
                timeout.CancelAfter(TimeSpan.FromSeconds(30));
                if (await approve(peer, timeout.Token) && !timeout.IsCancellationRequested)
                    await ctx.Response.WriteAsync(pairing.Code, timeout.Token);
                else ctx.Response.StatusCode = 403;
                return;
            }
            else if (!pairing.Matches(req.Headers.Authorization.ToString()))
            {
                ctx.Response.StatusCode = 401;
                return;
            }
            await next();
        });
    }
}
