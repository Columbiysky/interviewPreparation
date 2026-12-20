var builder = WebApplication.CreateBuilder(args);

builder.Services.AddSingleton<Greeter>();

var app = builder.Build();

app.MapGet("/health", () => Results.Ok(new
{
    status = "ok",
    service = "dotnet-api",
    environment = app.Environment.EnvironmentName,
}));

app.MapGet("/api/greet/{name}", (string name, Greeter greeter) =>
    Results.Ok(new { message = greeter.Greet(name) }));

app.Run();

public sealed class Greeter
{
    public string Greet(string name) =>
        string.IsNullOrWhiteSpace(name) ? "Hello, stranger!" : $"Hello, {name.Trim()}!";
}

// Lets a test project use WebApplicationFactory<Program> for integration tests.
public partial class Program { }
