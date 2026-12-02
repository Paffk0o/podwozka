// Image currently deployed in a container app (empty when the app does not exist yet).
// A separate module (nested deployment), because reading an `existing` resource with the same
// name as a resource deployed in the same template is a circular dependency for ARM.
param name string
param exists bool

resource app 'Microsoft.App/containerApps@2025-07-01' existing = if (exists) {
  name: name
}

output image string = exists ? app!.properties.template.containers[0].image : ''
