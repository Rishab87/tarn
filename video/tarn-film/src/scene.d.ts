declare module '*/website/scene.js' {
  const api: {
    render: (o: Record<string, unknown>) => Uint8ClampedArray;
    renderDeep: (o: Record<string, unknown>) => Uint8ClampedArray;
    phases: string[];
  };
  export default api;
}
