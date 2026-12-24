<!-- SPDX-License-Identifier: CC-BY-SA-4.0 -->
<!-- SPDX-FileCopyrightText: Lufox Digital GmbH -->

# Modern TYPO3 Core Patterns

How the Core lets classes register themselves, and what reviewers expect from a patch that adds such an extension point. Class names and paths were read on `main` (v15 in development) on 2026-12-24.

## Registration by Attribute

An extension point that takes classes from extensions uses three parts:

1. an attribute `As<Thing>` in `Classes/Attribute/` of the owning system extension, with the service tag in `TAG_NAME`
2. `registerAttributeForAutoconfiguration()` in its `Configuration/Services.php`, which adds the tag
3. a registry that gets the tagged services injected

```php
// Classes/Attribute/AsThing.php
#[\Attribute(\Attribute::TARGET_CLASS)]
final readonly class AsThing
{
    public const string TAG_NAME = 'myext.thing';

    public function __construct(public string $identifier) {}
}
```

```php
// Configuration/Services.php
return static function (ContainerConfigurator $container, ContainerBuilder $containerBuilder) {
    $containerBuilder->registerAttributeForAutoconfiguration(
        AsThing::class,
        static function (ChildDefinition $definition, AsThing $attribute): void {
            $definition->addTag(AsThing::TAG_NAME, ['identifier' => $attribute->identifier]);
        },
    );
};
```

```php
// The registry
public function __construct(
    #[AutowireLocator(AsThing::TAG_NAME, indexAttribute: 'identifier')]
    private readonly ServiceLocator $things,
) {}
```

`AutowireLocator` creates a service when it is asked for, `AutowireIterator` hands over all of them in order. A service that keeps state per use needs `$definition->setShared(false)`.

Examples to read before writing a new one:

| Attribute | Registry |
|---|---|
| `core/Classes/Attribute/AsRowUpdater.php` | `core/Classes/Upgrades/RowUpdater/RowUpdaterRegistry.php` |
| `core/Classes/Attribute/AsTextExtractor.php`, `AsFileRenderer.php`, `AsEventListener.php` | see their entries in `core/Configuration/Services.php` |

### Do not search for the classes yourself

A registry that lists a directory with `glob()`, reads the attribute by reflection and calls `new $className()` finds only the classes of its own directory, so an extension cannot register anything, and the created objects get no dependencies injected. The first version of [change 92025](https://review.typo3.org/c/Packages/TYPO3.CMS/+/92025) worked that way. The reviewer asked for the `As` prefix in the name and for Symfony dependency injection with a service locator.

### The failsafe container knows no tags

The install tool and some commands run in the failsafe container (Core `AGENTS.md`, section "Packages + bootstrap"). It is built from the `Classes/ServiceProvider.php` files alone, so neither `Services.php` nor the attribute has an effect there. An extension point that has to work in the install tool therefore needs a second way in `ServiceProvider.php`. Change 92025, still under review on 2026-12-24, does it like this:

- take the registry from the compiled container, but only when that container is already cached. Compiling it loads the classes of all extensions, and a class that does not fit the current Core ends in a fatal error that cannot be caught
- otherwise work with the classes of the Core only, and show a notice that says so
- keep the Core's own classes listed in the registry, because they must be found without a tag

Test both containers: a functional test covers the compiled one, a unit test of the service provider the failsafe one.

## Code From Extensions Can Fail

- Never swallow the error of a foreign class or configuration file. Go on without it and show or log the message.
- Run foreign code so that it cannot change the result of the Core's own code. In change 92025 a matcher of an extension could stop the traversal and so hide findings of the Core matchers, until each one got a traverser of its own.

## PHPStan and Test Assertions

- An assertion about something the types already say is reported as `staticMethod.alreadyNarrowedType` or `function.alreadyNarrowedType`. Assert behaviour instead, or put `@phpstan-ignore <identifier>` on the line when the check is meant for later changes.
- Do not assert the total number of registered classes. The next patch that adds one breaks the test.

## Resources

- [TYPO3 dependency injection](https://docs.typo3.org/m/typo3/reference-coreapi/main/en-us/ApiOverview/DependencyInjection/Index.html)
- [Symfony: service tags and autoconfiguration](https://symfony.com/doc/current/service_container/tags.html)
