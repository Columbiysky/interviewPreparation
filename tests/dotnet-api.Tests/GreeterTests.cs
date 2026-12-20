namespace DotnetApi.Tests;

public class GreeterTests
{
    [Theory]
    [InlineData("Ada", "Hello, Ada!")]
    [InlineData("  Grace ", "Hello, Grace!")]
    [InlineData("Пример", "Hello, Пример!")]
    public void Greet_formats_the_name(string input, string expected)
    {
        Assert.Equal(expected, new Greeter().Greet(input));
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData(null)]
    public void Greet_falls_back_on_blank_input(string? input)
    {
        Assert.Equal("Hello, stranger!", new Greeter().Greet(input!));
    }
}
